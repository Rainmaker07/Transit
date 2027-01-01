import BackgroundTasks
import Foundation
import Observation
import TransitKit
import UserNotifications

/// The user's scheduled trips (to work and back), the connection each one takes next, and the
/// notifications about them.
@MainActor
@Observable
final class CommuteStore {
    struct Status: Hashable {
        var due: Date
        var journey: Journey?
        var alerts: [CommuteAlert]
        var checkedAt: Date
        var error: String?
        /// The timetable couldn't be reached, as opposed to having no connection.
        var unreachable = false

        /// When to leave the start: the connection's planned departure, or the plan's time.
        var leaveBy: Date? { journey?.plannedDeparture }
    }

    private(set) var plans: [CommutePlan] = []
    private(set) var statuses: [UUID: Status] = [:]
    private(set) var isChecking = false
    /// Bumped when the calendar changes, so views showing `next` update.
    private(set) var eventsVersion = 0
    private var lastCheck: Date?
    private let weather = WeatherStore()

    static let refreshTaskId = "de.rainmaker07.transit.commute"
    /// One store for the app and for background checks.
    static let shared = CommuteStore()

    /// Entry point for the background refresh task.
    static func backgroundCheck() async {
        // First of all, so there is a next time even when iOS cuts this one short.
        shared.scheduleBackgroundCheck()
        await shared.checkAll(client: BVGClient(), speed: WalkingStore.savedSpeed)
        if let trips = TakenTripStore.shared?.trips {
            await LineAlerts.shared.check(client: BVGClient(), trips: trips)
        }
    }
    private static let plansKey = "commutePlans"
    private static let sentKey = "commuteAlertsSent"
    private static let watchedKey = "commuteWatched"
    private static let chosenKey = "commuteChosen"

    /// The connection the push server follows for a plan.
    private struct Watched: Codable {
        var journeyId: String
        var due: Date
        /// The connection picked, to find it again when the timetable refuses its token.
        var snapshot: JourneySnapshot?
    }
    /// By plan. Kept over restarts, or a plan deleted later would go on sending alerts.
    @ObservationIgnored private var watched: [UUID: Watched] = [:] {
        didSet {
            if let data = try? JSONEncoder().encode(watched) { UserDefaults.standard.set(data, forKey: Self.watchedKey) }
        }
    }

    /// The connection last picked for each plan, to notice when it is cancelled and another takes its place.
    @ObservationIgnored private var chosen: [UUID: Watched] = [:] {
        didSet {
            if let data = try? JSONEncoder().encode(chosen) { UserDefaults.standard.set(data, forKey: Self.chosenKey) }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.chosenKey),
           let decoded = try? JSONDecoder().decode([UUID: Watched].self, from: data) {
            chosen = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.watchedKey),
           let decoded = try? JSONDecoder().decode([UUID: Watched].self, from: data) {
            watched = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.plansKey),
           let decoded = try? JSONDecoder().decode([CommutePlan].self, from: data) {
            plans = CommutePlan.followingCalendar(decoded)
            if plans != decoded { persist() }
        }
    }

    /// Reads the saved trips again, after iCloud changed them.
    func reload() {
        guard let data = UserDefaults.standard.data(forKey: Self.plansKey),
              let decoded = try? JSONDecoder().decode([CommutePlan].self, from: data), decoded != plans else { return }
        plans = CommutePlan.followingCalendar(decoded)
        statuses = statuses.filter { id, _ in decoded.contains { $0.id == id } }
    }

    // MARK: Plans

    func save(_ plan: CommutePlan) {
        if let index = plans.firstIndex(where: { $0.id == plan.id }) {
            if plans[index] != plan {
                forget(plans[index])
                chosen[plan.id] = nil
            }
            plans[index] = plan
        } else {
            plans.append(plan)
        }
        statuses[plan.id] = nil
        persist()
    }

    /// Swaps stops for their current versions, by the old id.
    func replace(_ fixes: [String: Place]) {
        for plan in plans {
            var updated = plan
            updated.from = fixes[plan.from.id] ?? plan.from
            updated.to = fixes[plan.to.id] ?? plan.to
            if let via = plan.preferences.via { updated.preferences.via = fixes[via.id] ?? via }
            if updated != plan { save(updated) }
        }
    }

    func delete(_ plan: CommutePlan) {
        plans.removeAll { $0.id == plan.id }
        statuses[plan.id] = nil
        chosen[plan.id] = nil
        forget(plan)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.reminderId(plan)])
        persist()
    }

    /// Ends what the plan as it was has going: the server's alerts about its connection and the countdown.
    private func forget(_ plan: CommutePlan) {
        Task {
            await unwatch(plan.id)
            await LeaveNowActivity.end(planNamed: plan.name)
        }
    }

    private func unwatch(_ id: UUID) async {
        // While the server can't be reached it stays noted, for the next check.
        guard let old = watched[id], PushStore.shared.isActive else { return }
        watched[id] = nil
        await PushStore.shared.unwatch(journeyId: old.journeyId, kind: .commute)
    }

    /// Stops the server from following connections no plan takes any more. One under way stays: its plan
    /// is already due another day, but the user is on it.
    private func unwatchLeftovers() async {
        for (id, old) in watched {
            if old.due < .now.addingTimeInterval(-86_400) {
                watched[id] = nil
            } else if let plan = plans.first(where: { $0.id == id }), plan.alerts {
                let due = plan.occurrences(after: .now, count: 1, events: plannedEvents).first
                if old.due > .now, due != old.due { await unwatch(id) }
            } else {
                await unwatch(id)
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(plans) { UserDefaults.standard.set(data, forKey: Self.plansKey) }
    }

    /// The calendar's events, as saved by the calendar; read once per change, not per plan and redraw.
    @ObservationIgnored private var cachedEvents: [PlannedEvent]?
    @ObservationIgnored private var recheck: Task<Void, Never>?

    private var plannedEvents: [PlannedEvent] {
        if let cachedEvents { return cachedEvents }
        let events = UserDefaults.standard.data(forKey: "plannedEvents")
            .flatMap { try? JSONDecoder().decode([PlannedEvent].self, from: $0) } ?? []
        cachedEvents = events
        return events
    }

    /// The calendar changed: plans that follow it are due at other times. Several edits in a row
    /// (adding a week of shifts) lead to one check, two seconds after the last.
    func calendarChanged() {
        cachedEvents = nil
        eventsVersion += 1
        for plan in plans where plan.followsCalendar { statuses[plan.id] = nil }
        recheck?.cancel()
        guard plans.contains(where: \.followsCalendar) else { return }
        recheck = Task {
            try? await Task.sleep(for: .seconds(2))
            // A check under way still uses the old times, so wait for it rather than skip this one.
            while isChecking, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            await checkAll(client: BVGClient(), speed: WalkingStore.savedSpeed)
        }
    }

    /// The plan due next, with its status if checked.
    var next: (plan: CommutePlan, due: Date)? {
        _ = eventsVersion
        return plans
            .compactMap { plan in plan.occurrences(after: .now, count: 1, events: plannedEvents).first.map { (plan: plan, due: $0) } }
            .min { $0.due < $1.due }
    }

    /// The next times each plan runs, soonest first, for the watch.
    func upcoming(perPlan count: Int = 7, limit: Int = 14) -> [WatchState.Upcoming] {
        let all = plans.flatMap { plan in
            plan.occurrences(after: .now, count: count, events: plannedEvents).map {
                WatchState.Upcoming(plan: plan, due: $0, timing: plan.timing(for: $0, events: plannedEvents))
            }
        }
        return Array(all.sorted { $0.due < $1.due }.prefix(limit))
    }

    // MARK: Checking

    /// Checks again when the last check is more than five minutes old.
    func checkIfStale(client: BVGClient, speed: WalkingSpeed) async {
        if let lastCheck, Date.now.timeIntervalSince(lastCheck) < 5 * 60 {
            // Fresh enough: only show or update the countdown, e.g. when the app is opened.
            if let next, let status = statuses[next.plan.id] {
                await LeaveNowActivity.refresh(plan: next.plan, journey: status.journey, speed: speed)
            }
            return
        }
        await checkAll(client: client, speed: speed)
    }

    /// Looks up the connection for each plan due in the next `window`, works out alerts and sends
    /// the new ones, then schedules the reminders and the next background check.
    func checkAll(client: BVGClient, speed: WalkingSpeed, window: TimeInterval = 18 * 3600) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        lastCheck = .now
        await unwatchLeftovers()
        // All plans are looked up at once; what comes back is handled one after the other.
        var checks: [(plan: CommutePlan, due: Date, lookUp: Task<Status, Never>)] = []
        for plan in plans {
            guard let due = plan.occurrences(after: .now, count: 1, events: plannedEvents).first,
                  due.timeIntervalSinceNow < window else {
                statuses[plan.id] = nil
                continue
            }
            let before = chosen[plan.id].flatMap { $0.due == due ? $0 : nil }
            checks.append((plan, due, Task { await lookUp(plan, due: due, client: client, speed: speed, before: before) }))
        }
        for check in checks {
            var status = await check.lookUp.value
            if status.unreachable {
                // Try again soon rather than in five minutes.
                lastCheck = Date.now.addingTimeInterval(-4 * 60)
                // Without a connection the one found before still counts, with its reminder and countdown.
                if let before = statuses[check.plan.id], before.due == check.due, before.journey != nil {
                    status.journey = before.journey
                    status.alerts = before.alerts
                    status.checkedAt = before.checkedAt
                }
            }
            // The plan was changed or deleted meanwhile.
            guard plans.contains(check.plan) else { continue }
            await handle(status, of: check.plan, due: check.due, speed: speed)
        }
        await scheduleReminders()
        scheduleBackgroundCheck()
    }

    /// The connection for one plan at `due`, without sending anything; for the editor's preview.
    func preview(_ plan: CommutePlan, client: BVGClient, speed: WalkingSpeed) async -> Status? {
        guard let due = plan.occurrences(after: .now, count: 1, events: plannedEvents).first else { return nil }
        return await lookUp(plan, due: due, client: client, speed: speed)
    }

    private func handle(_ status: Status, of plan: CommutePlan, due: Date, speed: WalkingSpeed) async {
        var status = status
        // That the train changed stays on the card until the trip, although it is only found out once.
        if let before = statuses[plan.id], before.due == due, !status.alerts.contains(where: { $0.kind == .cancelled }) {
            status.alerts = before.alerts.filter { $0.kind == .cancelled && $0.tag != nil } + status.alerts
        }
        statuses[plan.id] = status
        // Known before this check, the server has told about a delay itself.
        let serverTells = status.journey.map { PushStore.shared.follows(journeyId: $0.id, kind: .commute) } ?? false
        if let journey = status.journey {
            chosen[plan.id] = Watched(journeyId: journey.id, due: due, snapshot: JourneySnapshot(journey).compact)
        }
        if plan.alerts, let journey = status.journey {
            // The server must know the connection before it is told about the countdown, and forget the one before.
            if let before = watched[plan.id], before.journeyId != journey.id { await unwatch(plan.id) }
            if await PushStore.shared.watch(journey, kind: .commute, title: plan.name) { watched[plan.id] = Watched(journeyId: journey.id, due: due) }
        }
        if next?.plan.id == plan.id {
            await LeaveNowActivity.refresh(plan: plan, journey: status.journey, speed: speed)
        }
        if plan.alerts, !status.unreachable {
            var alerts = status.alerts
            if let journey = status.journey { alerts += await winterAlert(for: plan, journey: journey) }
            await send(alerts, for: plan, due: due, toldByServer: serverTells ? [.delayed] : [])
        }
    }

    /// A warning about ice or snow where the trip starts, when it is likely or the German Weather Service warns.
    private func winterAlert(for plan: CommutePlan, journey: Journey) async -> [CommuteAlert] {
        guard WeatherStore.winterEnabled, let place = plan.from.coordinate,
              let leave = journey.departure ?? journey.plannedDeparture,
              let advice = await weather.groundAdvice(near: place, at: leave),
              advice.risk >= .possibleIce || advice.warning != nil else { return [] }
        let extra = advice.slowdown > 1 ? " Allow about \(Int(((advice.slowdown - 1) * 100).rounded()))% more time for the walk." : ""
        return [CommuteAlert(kind: .weather, title: "\(plan.name): \(advice.message ?? "Weather warning")",
                             body: "\(advice.warning.map { "German Weather Service: \($0)." } ?? "")\(extra)".trimmingCharacters(in: .whitespaces))]
    }

    /// - Parameter before: the connection picked at the last check, to tell when it is cancelled.
    private func lookUp(_ plan: CommutePlan, due: Date, client: BVGClient, speed: WalkingSpeed, before: Watched? = nil) async -> Status {
        // Search a little before the time, so the first connection from it is among the results.
        let timing = plan.timing(for: due, events: plannedEvents)
        let time: BVGClient.TimeReference = timing == .leaveAt
            ? .departure(due.addingTimeInterval(-5 * 60))
            : .arrival(due)
        do {
            let response = try await client.journeys(
                from: plan.from, to: plan.to, time: time, results: 6,
                settings: SearchSettings.saved.with(plan.preferences), remarks: true, polylines: true
            )
            let journey = plan.pick(from: response.journeys, due: due, timing: timing)
            var alerts = journey.map {
                CommuteAlert.check(plan, journey: $0, speed: speed, arriveBy: timing == .arriveBy ? due : nil)
            } ?? []
            if let before, before.journeyId != journey?.id {
                // Another connection than last time: because the one before doesn't run any more? The search
                // may leave a cancelled one out, so it is asked for by itself. An id is a token unless there was none.
                var lost = response.journeys.first { $0.id == before.journeyId }
                if lost == nil { lost = try? await client.refreshJourney(token: before.journeyId, known: before.snapshot?.journey) }
                if let lost, lost.legs.contains(where: \.cancelled) {
                    alerts.insert(.replaced(plan, lost: lost, by: journey), at: 0)
                }
            }
            return Status(due: due, journey: journey, alerts: alerts, checkedAt: .now,
                          error: journey == nil ? "No connection found for these settings." : nil)
        } catch {
            return Status(due: due, journey: nil, alerts: [], checkedAt: .now, error: error.localizedDescription, unreachable: true)
        }
    }

    // MARK: Notifications

    /// Whether the user already allowed notifications, without asking.
    static func mayNotify() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    /// Asks for permission to notify. False if the user said no.
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Sends alerts not sent before for this trip; a delay again when it has grown.
    /// - Parameter toldByServer: kinds the push server tells about: only noted here, so they aren't told twice.
    private func send(_ alerts: [CommuteAlert], for plan: CommutePlan, due: Date, toldByServer: Set<CommuteAlert.Kind> = []) async {
        var sent = Set(UserDefaults.standard.stringArray(forKey: Self.sentKey) ?? [])
        let center = UNUserNotificationCenter.current()
        for alert in alerts {
            guard let key = alert.keyToSend(prefix: "\(plan.id)|\(CommutePlan.dayKey(due))", sent: sent) else { continue }
            if toldByServer.contains(alert.kind) { sent.insert(key); continue }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            content.threadIdentifier = plan.id.uuidString
            try? await center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
            sent.insert(key)
        }
        // Keep the list from growing for ever.
        let today = CommutePlan.dayKey(.now)
        let recent = sent.filter { key in key.split(separator: "|").dropFirst().first.map { $0 >= Substring(today) } ?? false }
        UserDefaults.standard.set(Array(recent), forKey: Self.sentKey)
    }

    private static func reminderId(_ plan: CommutePlan) -> String { "commute-reminder-\(plan.id)" }

    /// "Leave in 10 min" before each checked trip.
    private func scheduleReminders() async {
        let center = UNUserNotificationCenter.current()
        for plan in plans {
            center.removePendingNotificationRequests(withIdentifiers: [Self.reminderId(plan)])
            guard plan.alerts, plan.reminderMinutes > 0,
                  let status = statuses[plan.id], let journey = status.journey,
                  let leave = journey.departure ?? journey.plannedDeparture else { continue }
            let fire = leave.addingTimeInterval(-Double(plan.reminderMinutes * 60))
            guard fire > .now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "\(plan.name): leave at \(TimeOfDay(leave).label)"
            let lines = journey.transitLegs.compactMap { $0.line?.name }.joined(separator: " → ")
            content.body = lines.isEmpty ? "To \(plan.to.name)." : "\(lines) to \(plan.to.name)."
            content.sound = .default
            content.threadIdentifier = plan.id.uuidString
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.reminderId(plan), content: content, trigger: trigger))
        }
    }

    // MARK: Background

    /// Asks iOS to wake the app before the next trip: every 15 minutes in the two hours before
    /// one, otherwise 90 minutes ahead of it. iOS decides when it actually runs.
    func scheduleBackgroundCheck() {
        var earliest: Date?
        if plans.contains(where: \.alerts), let next {
            let lead = next.due.timeIntervalSinceNow
            earliest = lead < 2 * 3600 ? Date.now.addingTimeInterval(15 * 60) : next.due.addingTimeInterval(-90 * 60)
        }
        // Disruption alerts on usual lines want a look about every hour.
        if LineAlerts.enabled {
            let hourly = Date.now.addingTimeInterval(3600)
            earliest = min(earliest ?? hourly, hourly)
        }
        guard let earliest else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
        request.earliestBeginDate = earliest
        try? BGTaskScheduler.shared.submit(request)
    }
}

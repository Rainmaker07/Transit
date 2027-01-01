@preconcurrency import ActivityKit
import BackgroundTasks
import Foundation
import Observation
import TransitKit
import UserNotifications

/// The trip the user is on right now: ticked as "I took this" before it ended. Sends "leave now"
/// and "next stop" notifications, keeps an eye on delays and shows a Live Activity.
@MainActor
@Observable
final class LiveTripStore {
    static let shared = LiveTripStore()
    static let refreshTaskId = "de.rainmaker07.transit.livetrip"
    private static let savedKey = "liveTrip"
    private static let alertPrefix = "livetrip-"

    /// Settings, in UserDefaults so that the background task can read them.
    static var alertsOn: Bool { UserDefaults.standard.object(forKey: "liveTripAlerts") as? Bool ?? true }
    static var activityOn: Bool { UserDefaults.standard.object(forKey: "liveActivity") as? Bool ?? true }

    private struct Saved: Codable {
        var token: String
        var journeyId: String
        var destination: String
        var arrival: Date
        var hints: [Int: String]
        var exits: [Int: String]
        /// The walks Flink added to or from an address, put back after each look-up.
        var walks: AddedWalks?
        /// What the user was last told, which delays are measured from.
        var told: TripAlerts.Told?
        /// The link others follow this trip with, while it is shared.
        var shareId: String?
        /// The connection itself, so it can be found again after a restart. nil for trips started earlier.
        var snapshot: JourneySnapshot?
    }

    private(set) var journey: Journey?
    private(set) var updated: Date?
    private(set) var error: String?
    private var saved: Saved?
    /// Set to open the screen with other connections for a trip that no longer works.
    var showAnotherWay = false

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-sampleBreak") {
            let sample = Self.sampleBreak()
            journey = sample
            updated = .now
            saved = Saved(token: "sample", journeyId: sample.id, destination: sample.legs.last?.destination.name ?? "",
                          arrival: sample.arrival ?? .now, hints: [:], exits: [:])
            return
        }
        #endif
        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let decoded = try? JSONDecoder().decode(Saved.self, from: data),
           decoded.arrival > .now.addingTimeInterval(-15 * 60) {
            saved = decoded
            // Shown at once with the times as last seen; the first look-up brings the rest.
            journey = decoded.snapshot?.journey
        }
    }

    var isActive: Bool { saved != nil }
    var destination: String? { saved?.destination }
    /// Where to board and which exit to take, by ride, as chosen when the trip was started.
    var hints: [Int: String] { saved?.hints ?? [:] }
    var exits: [Int: String] { saved?.exits ?? [:] }

    /// The trip as the watch gets to know it.
    func watchTrip(phoneAlerts: Bool) -> WatchState.Trip? {
        guard let saved, saved.arrival > .now.addingTimeInterval(-LiveActivitySweep.tripGrace) else { return nil }
        return WatchState.Trip(token: saved.token, journeyId: saved.journeyId, destination: saved.destination,
                               arrival: saved.arrival, hints: saved.hints, exits: saved.exits, walks: saved.walks,
                               phoneAlerts: phoneAlerts, snapshot: saved.snapshot?.compact)
    }

    func isLive(_ journeyId: String) -> Bool { saved?.journeyId == journeyId }

    func isLive(_ journey: Journey) -> Bool { saved?.journeyId == journey.id }

    /// Whether a journey can still be followed: it hasn't arrived yet.
    static func canFollow(_ journey: Journey) -> Bool {
        (journey.arrival ?? .distantPast) > .now && journey.refreshToken != nil
    }

    // MARK: Start and stop

    /// - Parameter mayAsk: whether iOS may ask to allow notifications; not when started from the watch,
    ///   while the phone is in a pocket.
    func start(_ journey: Journey, advice: [Int: LegBoardingAdvice], speed: WalkingSpeed, mayAsk: Bool = true) async {
        guard Self.canFollow(journey), let token = journey.refreshToken else { return }
        // Only one trip is followed at a time: the server must stop telling about the one before.
        if let previous = saved?.journeyId, previous != journey.id {
            Task { await PushStore.shared.unwatch(journeyId: previous, kind: .trip) }
        }
        stopActivities()
        // A trip changed on the way, or started again: whoever has the link keeps seeing it.
        let sharedAs = saved?.shareId
        var hints: [Int: String] = [:]
        var exits: [Int: String] = [:]
        for (index, item) in advice {
            if let option = item.recommended {
                hints[index] = option.section.instruction
                exits[index] = option.exit.name
            }
        }
        saved = Saved(token: token, journeyId: journey.id, destination: journey.legs.last?.destination.name ?? "",
                      arrival: journey.arrival ?? .now, hints: hints, exits: exits, walks: journey.addedWalks, told: .init(journey),
                      shareId: sharedAs, snapshot: .init(journey))
        persist()
        self.journey = journey
        updated = .now
        if Self.alertsOn {
            let allowed = mayAsk ? await CommuteStore.requestPermission() : await CommuteStore.mayNotify()
            if allowed { await scheduleAlerts(for: journey, speed: speed) }
            // Perhaps allowed only now: then the watch leaves the notifications to the phone.
            WatchLink.shared.update()
        }
        // Stopped or replaced while iOS asked about notifications.
        guard isLive(journey) else { return }
        // The server must know the trip before it is told about the activity, or it refuses the activity's token.
        let followed = await PushStore.shared.watch(journey, kind: .trip, title: Self.title(to: journey.legs.last?.destination.name))
        if followed, let sharedAs, isLive(journey) {
            _ = try? await PushStore.shared.share(watchId: PushProtocol.Watch.id(for: journey, kind: .trip), previous: sharedAs)
        }
        guard isLive(journey) else { return }
        // The trip replaces a leave-now countdown.
        await LeaveNowActivity.endAll()
        guard isLive(journey) else { return }
        startActivity(journey, speed: speed)
        // Now that it is on the lock screen, the notifications that would only repeat it go.
        if Self.alertsOn, activityShowing, await CommuteStore.mayNotify() { await scheduleAlerts(for: journey, speed: speed) }
        scheduleBackgroundRefresh()
        await LiveActivityPush.resync()
    }

    private static func title(to destination: String?) -> String { "Your trip to \(destination ?? "your destination")" }

    func stop() {
        // By the saved id: after a restart the journey itself may not have been loaded yet.
        if let id = saved?.journeyId { Task { await PushStore.shared.unwatch(journeyId: id, kind: .trip) } }
        saved = nil
        journey = nil
        persist()
        Task { await removeAlerts() }
        stopActivities()
    }

    private func persist() {
        if let saved, let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.savedKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.savedKey)
        }
        WatchLink.shared.update()
    }

    // MARK: Sharing

    /// The page others follow this trip on, while it is shared.
    var shareURL: URL? { saved?.shareId.flatMap { PushStore.shared.shareURL(id: $0) } }

    func startSharing() async throws {
        guard let saved, var journey else { return }
        let push = PushStore.shared
        let watchId = PushProtocol.Watch.id(journeyId: saved.journeyId, kind: .trip)
        if !push.follows(journeyId: saved.journeyId, kind: .trip) {
            journey.refreshToken = saved.token
            guard journey.id == saved.journeyId,
                  await push.watch(journey, kind: .trip, title: Self.title(to: saved.destination)) else {
                throw URLError(.cannotConnectToHost, userInfo: [NSLocalizedDescriptionKey: "The push server can't follow this trip."])
            }
        }
        let shared = try await push.share(watchId: watchId, previous: saved.shareId)
        guard self.saved?.journeyId == saved.journeyId else { return }
        self.saved?.shareId = shared.id
        persist()
    }

    func stopSharing() {
        guard let saved, saved.shareId != nil else { return }
        self.saved?.shareId = nil
        persist()
        Task { await PushStore.shared.stopSharing(watchId: PushProtocol.Watch.id(journeyId: saved.journeyId, kind: .trip)) }
    }

    // MARK: Refresh

    /// Loads the current times; tells the user about cancellations and delays, then moves the
    /// notifications and the Live Activity to the new times. Ends the trip once it has arrived.
    func refresh(client: BVGClient, speed: WalkingSpeed) async {
        guard let saved, saved.token != "sample" else { return }
        if saved.arrival < .now.addingTimeInterval(-LiveActivitySweep.tripGrace) {
            stop()
            return
        }
        // Also after a failed look-up or when iOS cuts the time short: without a next one the trip and its
        // Live Activity would stay on until the app is opened.
        defer { scheduleBackgroundRefresh() }
        do {
            let fresh = try await client.refreshJourney(token: saved.token, keeping: saved.walks, remarks: true, known: journey)
            // Stopped or replaced by another trip while the answer was on its way.
            guard self.saved?.journeyId == saved.journeyId else { return }
            let told = saved.told ?? journey.map(TripAlerts.Told.init)
            if told == nil { self.saved?.told = .init(fresh) }
            if let told, let change = TripAlerts.change(from: told, to: fresh) {
                self.saved?.told = .init(fresh)
                // A server that follows the trip tells about it, even while the app sleeps.
                let push = PushStore.shared
                let serverTells = push.follows(journeyId: saved.journeyId, kind: .trip)
                    && (change.kind != .missed || push.tellsMissedChanges)
                if Self.alertsOn, !serverTells,
                   AlertPreferences.saved().allows(change.kind, activityShowing: activityShowing) {
                    await deliver(change, after: nil)
                }
                guard self.saved?.journeyId == saved.journeyId else { return }
            } else {
                self.saved?.told?.settle(with: fresh)
            }
            journey = fresh
            updated = .now
            TakenTripStore.shared?.update(journeyId: saved.journeyId, from: fresh)
            error = nil
            self.saved?.arrival = fresh.arrival ?? saved.arrival
            var snapshot = fresh
            snapshot.refreshToken = saved.token
            self.saved?.snapshot = .init(snapshot)
            persist()
            if Self.alertsOn { await scheduleAlerts(for: fresh, speed: speed) }
            guard self.saved?.journeyId == saved.journeyId else { return }
            // The server couldn't be reached when the trip was started: it takes over from here. The trip
            // goes by the id it was started with, or the server would follow it twice.
            if PushStore.shared.isActive, !PushStore.shared.follows(journeyId: saved.journeyId, kind: .trip) {
                var known = fresh
                known.refreshToken = saved.token
                if known.id == saved.journeyId {
                    await PushStore.shared.watch(known, kind: .trip, title: Self.title(to: saved.destination))
                    guard self.saved?.journeyId == saved.journeyId else {
                        await PushStore.shared.unwatch(journeyId: saved.journeyId, kind: .trip)
                        return
                    }
                }
            }
            let wasShowing = activityShowing
            await updateActivity(fresh, speed: speed)
            // Put on the lock screen only now, or swiped away: the waiting notifications follow.
            if Self.alertsOn, activityShowing != wasShowing, isLive(fresh) { await scheduleAlerts(for: fresh, speed: speed) }
            await LiveActivityPush.resync()
        } catch is CancellationError {
        } catch {
            guard self.saved?.journeyId == saved.journeyId else { return }
            self.error = error.localizedDescription
            // A finished trip may no longer be known to the timetable; it must still go.
            if saved.arrival < .now.addingTimeInterval(-LiveActivitySweep.tripGrace) { stop() }
        }
    }

    /// Refreshes when the last update is more than a minute old.
    func refreshIfStale(client: BVGClient, speed: WalkingSpeed) async {
        guard isActive else { return }
        if let updated, Date.now.timeIntervalSince(updated) < 60, journey != nil { return }
        await refresh(client: client, speed: speed)
    }

    static func backgroundRefresh() async {
        await shared.refresh(client: BVGClient(), speed: WalkingStore.savedSpeed)
    }

    private func scheduleBackgroundRefresh() {
        guard isActive else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskId)
        // Every five minutes, but at least once after the trip is over, so the activity can be ended.
        var begin = Date.now.addingTimeInterval(5 * 60)
        if let arrival = saved?.arrival {
            let afterTrip = arrival.addingTimeInterval(LiveActivitySweep.tripGrace + 30)
            if afterTrip > .now { begin = min(begin, afterTrip) }
        }
        request.earliestBeginDate = begin
        try? BGTaskScheduler.shared.submit(request)
    }

    /// A notification about the trip was tapped: when it no longer works, show the other ways.
    func openFromNotification() async {
        guard isActive else { return }
        await refresh(client: BVGClient(), speed: WalkingStore.savedSpeed)
        if let journey, TripBreak.of(journey) != nil { showAnotherWay = true }
    }

    #if DEBUG
    /// A U7 running late into a missed U8, for screenshots.
    private static func sampleBreak() -> Journey {
        func stop(_ id: String, _ name: String) -> Place { Place(kind: .stop, id: id, name: name) }
        let now = Date.now
        func ride(_ line: String, _ from: Place, _ to: Place, _ start: Double, _ end: Double, delay: Int) -> Leg {
            var leg = Leg(origin: from, destination: to)
            leg.line = Line(name: line, product: .subway)
            leg.direction = line == "U7" ? "Rathaus Spandau" : "Wittenau"
            leg.plannedDeparture = now.addingTimeInterval(start * 60)
            leg.plannedArrival = now.addingTimeInterval(end * 60)
            leg.departure = leg.plannedDeparture?.addingTimeInterval(Double(delay))
            leg.arrival = leg.plannedArrival?.addingTimeInterval(Double(delay))
            leg.departureDelay = delay
            leg.arrivalDelay = delay
            return leg
        }
        let change = stop("900078101", "U Hermannplatz")
        return Journey(legs: [
            ride("U7", stop("900078201", "U Rathaus Neukölln"), change, -1, 1, delay: 360),
            ride("U8", change, stop("900100003", "S+U Alexanderplatz Bhf"), 4, 16, delay: 0),
        ])
    }
    #endif

    // MARK: Notifications

    /// Whether the followed trip is on the lock screen right now.
    private var activityShowing: Bool {
        Activity<TripActivityAttributes>.activities.contains {
            !$0.attributes.leaveNow && ($0.activityState == .active || $0.activityState == .stale)
        }
    }

    /// The choices under Alerts changed: the notifications waiting and the server follow them.
    func alertChoicesChanged(speed: WalkingSpeed) async {
        guard let saved, var journey else { return }
        if Self.alertsOn, await CommuteStore.mayNotify() { await scheduleAlerts(for: journey, speed: speed) }
        journey.refreshToken = saved.token
        if journey.id == saved.journeyId, PushStore.shared.follows(journeyId: saved.journeyId, kind: .trip) {
            await PushStore.shared.watch(journey, kind: .trip, title: Self.title(to: saved.destination))
        }
    }

    private func scheduleAlerts(for journey: Journey, speed: WalkingSpeed) async {
        await removeAlerts()
        let alerts = TripAlerts.plan(for: journey, speed: speed, hints: saved?.hints ?? [:], exits: saved?.exits ?? [:])
        let choices = AlertPreferences.saved()
        let showing = activityShowing
        for alert in alerts where choices.allows(alert.kind, activityShowing: showing) {
            // The trip was stopped meanwhile, and its notifications taken away.
            guard isLive(journey) else { return }
            await deliver(alert, after: alert.fireDate)
        }
    }

    private func deliver(_ alert: TripAlert, after date: Date?) async {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.threadIdentifier = "livetrip"
        content.interruptionLevel = [.getOff, .leave, .missed].contains(alert.kind) ? .timeSensitive : .active
        var trigger: UNNotificationTrigger?
        if let date {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        }
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.alertPrefix + alert.id, content: content, trigger: trigger)
        )
    }

    private func removeAlerts() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.alertPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    // MARK: Live Activity

    private func content(_ journey: Journey, speed: WalkingSpeed) -> ActivityContent<TripActivityAttributes.ContentState> {
        let state = TripActivityAttributes.ContentState(journey: journey, speed: speed,
                                                        hints: saved?.hints ?? [:], exits: saved?.exits ?? [:])
        // Stale at the next change (leaving, a ride departing or arriving), which makes the lock screen draw again.
        return ActivityContent(state: state, staleDate: state.nextChange(after: .now)?.addingTimeInterval(1) ?? state.arrival.addingTimeInterval(10 * 60))
    }

    private func startActivity(_ journey: Journey, speed: WalkingSpeed) {
        guard Self.activityOn, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = TripActivityAttributes(destination: saved?.destination ?? "",
                                                watchId: PushProtocol.Watch.id(for: journey, kind: .trip))
        // With push on, the server can keep the activity up to date while the app sleeps.
        if let activity = try? Activity.request(attributes: attributes, content: content(journey, speed: speed),
                                                pushType: PushStore.shared.isActive ? .token : nil) {
            LiveActivityPush.observe(activity)
        }
    }

    private func updateActivity(_ journey: Journey, speed: WalkingSpeed) async {
        let activities = Activity<TripActivityAttributes>.activities.filter { !$0.attributes.leaveNow }
        if activities.isEmpty {
            // The trip replaces a leave-now countdown.
            await LeaveNowActivity.endAll()
            startActivity(journey, speed: speed)
            return
        }
        for activity in activities {
            await activity.update(content(journey, speed: speed))
        }
    }

    private func stopActivities() {
        for activity in Activity<TripActivityAttributes>.activities where !activity.attributes.leaveNow {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

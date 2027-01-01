import Foundation
import Observation
import TransitKit
import UserNotifications
import WidgetKit

/// The watch app's state: what the iPhone sent, and the trip being followed.
@MainActor
@Observable
final class WatchStore {
    static let shared = WatchStore()
    private static let alertPrefix = "trip-"
    private static let stoppedKey = "watchStopped"

    private(set) var state = WatchData.state
    private(set) var followed = WatchData.followed
    /// The followed trip with its current times.
    private(set) var journey: Journey?
    private(set) var updated: Date?
    private(set) var error: String?
    /// Set while a trip is being handed to the iPhone.
    private(set) var isStarting = false

    private let client = BVGClient()

    // MARK: From the iPhone

    func receive(_ new: WatchState) {
        // The phone repeats itself at every launch; iOS only lets the widgets load again so many times a day.
        let before = (state: state, followed: followed)
        defer {
            if before.state != state || before.followed != followed { WidgetCenter.shared.reloadAllTimelines() }
        }
        if new != state {
            state = new
            WatchData.state = new
            WidgetCenter.shared.invalidateConfigurationRecommendations()
        }
        // Stopped here while the phone was out of reach: what it sent before doesn't bring the trip back.
        if let stopped = UserDefaults.standard.string(forKey: Self.stoppedKey) {
            if new.trip?.journeyId == stopped { return }
            UserDefaults.standard.removeObject(forKey: Self.stoppedKey)
        }
        if let trip = new.trip, !trip.isOver() {
            let isNew = followed?.trip.journeyId != trip.journeyId
            follow(trip, byPhone: true)
            if isNew {
                journey = nil
                Task { await refresh() }
            } else {
                Task { await scheduleAlerts() }
            }
        } else if followed?.byPhone == true {
            clear()
        }
    }

    // MARK: Following

    func isFollowing(_ journey: Journey) -> Bool { followed?.trip.journeyId == journey.id }

    /// Follows a journey: on the iPhone, where it also counts in your trips and shows on the lock screen,
    /// or here alone while the phone is out of reach.
    func start(_ journey: Journey, advice: [Int: LegBoardingAdvice]) async {
        guard let token = journey.refreshToken, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        // This trip replaces the one the phone last told about.
        UserDefaults.standard.set(state.trip.flatMap { $0.journeyId == journey.id ? nil : $0.journeyId }, forKey: Self.stoppedKey)
        let trip = WatchState.Trip(token: token, journeyId: journey.id, destination: journey.legs.last?.destination.name ?? "",
                                   arrival: journey.arrival ?? .now, hints: advice.compactMapValues { $0.recommended?.section.instruction },
                                   exits: advice.compactMapValues { $0.recommended?.exit.name }, walks: journey.addedWalks,
                                   snapshot: JourneySnapshot(journey).compact)
        self.journey = journey
        updated = .now
        error = nil
        follow(trip, byPhone: false)
        WidgetCenter.shared.reloadAllTimelines()
        let reply = await PhoneLink.shared.ask(.follow(token: token, walks: journey.addedWalks, snapshot: trip.snapshot))
        // Stopped again, or taken over by what the phone sent, while it answered.
        guard let followed, followed.trip.journeyId == trip.journeyId else { return }
        if let reply, reply.done, !followed.byPhone {
            var known = trip
            known.phoneAlerts = reply.phoneAlerts
            follow(known, byPhone: true)
        }
        await scheduleAlerts()
    }

    func stop() {
        guard let id = followed?.trip.journeyId else { return }
        UserDefaults.standard.set(id, forKey: Self.stoppedKey)
        clear()
        WidgetCenter.shared.reloadAllTimelines()
        Task { _ = await PhoneLink.shared.ask(.stop(journeyId: id)) }
    }

    private func follow(_ trip: WatchState.Trip, byPhone: Bool) {
        let item = WatchData.Followed(trip: trip, byPhone: byPhone)
        guard item != followed else { return }
        followed = item
        WatchData.followed = item
    }

    private func clear() {
        followed = nil
        WatchData.followed = nil
        journey = nil
        updated = nil
        error = nil
        Task { await removeAlerts() }
    }

    /// Loads the current times. Ends the trip a few minutes after it has arrived.
    func refresh() async {
        guard let current = followed else { return }
        if current.trip.isOver() {
            clear()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        do {
            let known = journey ?? current.trip.snapshot?.journey
            var fresh = try await client.refreshJourney(token: current.trip.token, keeping: current.trip.walks, known: known)
            // Stopped or replaced meanwhile.
            guard followed?.trip.journeyId == current.trip.journeyId, var trip = followed?.trip else { return }
            fresh.refreshToken = trip.token
            journey = fresh
            updated = .now
            error = nil
            if let arrival = fresh.arrival, arrival != trip.arrival {
                trip.arrival = arrival
                follow(trip, byPhone: followed?.byPhone ?? false)
            }
            await scheduleAlerts()
        } catch is CancellationError {
        } catch {
            guard followed?.trip.journeyId == current.trip.journeyId else { return }
            self.error = error.localizedDescription
        }
    }

    func refreshIfStale() async {
        if let updated, journey != nil, Date.now.timeIntervalSince(updated) < 45 { return }
        await refresh()
    }

    // MARK: Wrist taps

    /// "Leave now" and "get off next", timed on the watch, unless the iPhone sends them: those reach the wrist by themselves.
    private func scheduleAlerts() async {
        await removeAlerts()
        guard let trip = followed?.trip, !trip.phoneAlerts, let journey else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for alert in TripAlerts.plan(for: journey, speed: state.speed, hints: trip.hints, exits: trip.exits) {
            // Stopped, or taken over by the phone, meanwhile.
            guard let now = followed?.trip, now.journeyId == trip.journeyId, !now.phoneAlerts else { return await removeAlerts() }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.fireDate.timeIntervalSinceNow), repeats: false)
            try? await center.add(UNNotificationRequest(identifier: Self.alertPrefix + alert.id, content: content, trigger: trigger))
        }
    }

    private func removeAlerts() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.alertPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    // MARK: Where to board

    /// The exit data Flink comes with; read once, off the main thread.
    @ObservationIgnored private var bundled: Task<ExitDatabase, Never>?
    /// The same with your own entries and preferred exits, put together once per change of them.
    @ObservationIgnored private var merged: (entries: [PlatformExitInfo], preferences: [String: String], database: Task<ExitDatabase, Never>)?

    private func exits() -> Task<ExitDatabase, Never> {
        let entries = state.exitEntries
        let preferences = state.exitPreferences
        if let merged, merged.entries == entries, merged.preferences == preferences { return merged.database }
        let load = bundled ?? Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: "platform_exits", withExtension: "json"),
                  let data = try? Data(contentsOf: url), let database = try? ExitDatabase.load(from: data)
            else { return ExitDatabase(platforms: []) }
            return database
        }
        bundled = load
        let database = Task.detached(priority: .userInitiated) {
            let base = await load.value
            let corrected = Set(entries.map(\.id))
            var database = ExitDatabase(platforms: entries + base.platforms.filter { !corrected.contains($0.id) })
            database.preferences = preferences
            return database
        }
        merged = (entries, preferences, database)
        return database
    }

    func advice(for journey: Journey) async -> [Int: LegBoardingAdvice] {
        let database = await exits().value
        return await Task.detached(priority: .userInitiated) { BoardingAdvisor.advice(for: journey, database: database) }.value
    }

    #if DEBUG
    /// Sample content for the screenshots made by CI.
    func showSample(state: WatchState, journey: Journey?, trip: WatchState.Trip?) {
        self.state = state
        self.journey = journey
        updated = .now
        followed = trip.map { .init(trip: $0, byPhone: true) }
    }
    #endif
}

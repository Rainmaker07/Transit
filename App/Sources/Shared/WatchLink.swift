import Foundation
import TransitKit
import UIKit
@preconcurrency import WatchConnectivity

/// The iPhone's side of the watch app: sends it your places, coming trips and the trip being followed,
/// and follows or stops a trip when asked to on the watch.
@MainActor
final class WatchLink: NSObject {
    static let shared = WatchLink()

    private var lastSent: WatchState?
    private var pending: Task<Void, Never>?
    /// Requests are handled one after the other, so a stop never overtakes the start before it.
    private var work: Task<Void, Never>?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: To the watch

    /// Sends the current state if it changed; several changes in a row lead to one message.
    func update() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await send()
        }
    }

    private func send() async {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let phoneAlerts = await Self.phoneAlerts()
        let state = Self.state(phoneAlerts: phoneAlerts)
        guard state != lastSent, let data = try? state.encodedForWatch() else { return }
        if (try? session.updateApplicationContext(["state": data])) != nil { lastSent = state }
    }

    /// The iPhone's notifications reach the watch too. With them turned off in Flink, the watch keeps quiet as well.
    private static func phoneAlerts() async -> Bool {
        if !LiveTripStore.alertsOn { return true }
        return await CommuteStore.mayNotify()
    }

    private static func state(phoneAlerts: Bool) -> WatchState {
        func saved<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        var state = WatchState()
        state.home = saved("savedHome", Place.self)
        state.work = saved("savedWork", Place.self)
        state.recents = saved("recentPlaces", [Place].self) ?? []
        state.upcoming = CommuteStore.shared.upcoming()
        let settings = SearchSettings.saved
        state.speed = settings.speed
        state.maxWalkToStop = settings.maxWalkToStop
        state.vbbOnly = settings.vbbOnly
        state.preferences = settings.preferences
        state.trip = LiveTripStore.shared.watchTrip(phoneAlerts: phoneAlerts)
        state.exitEntries = ExitStore.shared?.userEntries ?? []
        state.exitPreferences = ExitStore.shared?.preferences ?? [:]
        return state
    }

    // MARK: From the watch

    fileprivate func receive(_ data: Data, reply: @escaping @Sendable (Data) -> Void) {
        let previous = work
        // Time to look up the trip and tell the push server, also while the phone is locked.
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        work = Task {
            await previous?.value
            await handle(data, reply: reply)
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    private func handle(_ data: Data, reply: @Sendable (Data) -> Void) async {
        func answer(_ done: Bool, alerts: Bool = false) {
            reply((try? JSONEncoder().encode(WatchReply(done: done, phoneAlerts: alerts))) ?? Data())
        }
        guard let request = try? JSONDecoder().decode(WatchRequest.self, from: data) else { return answer(false) }
        switch request {
        case let .stop(journeyId):
            if LiveTripStore.shared.isLive(journeyId) { LiveTripStore.shared.stop() }
            answer(true)
        case let .follow(token, walks, snapshot):
            guard var journey = try? await BVGClient().refreshJourney(token: token, keeping: walks, remarks: true,
                                                                      known: snapshot?.journey) else { return answer(false) }
            // The timetable may name the same journey differently; both sides must know it by one id.
            journey.refreshToken = token
            guard LiveTripStore.canFollow(journey) else { return answer(false) }
            let phoneAlerts = await Self.phoneAlerts()
            answer(true, alerts: phoneAlerts)
            guard !LiveTripStore.shared.isLive(journey) else { return update() }
            let advice = BoardingAdvisor.advice(for: journey, database: await exits())
            // Ticked, as on the iPhone, so it counts in your trips.
            // Not once more when it was changed there: that would add the connection that wasn't taken.
            if let taken = TakenTripStore.shared, !taken.isRecorded(journey) { taken.toggle(journey, advice: advice) }
            await LiveTripStore.shared.start(journey, advice: advice, speed: WalkingStore.savedSpeed, mayAsk: false)
        }
    }

    /// The exit data, which the app reads in the background when it starts.
    private func exits() async -> ExitDatabase {
        for _ in 0..<20 where ExitStore.shared?.bundled.isEmpty ?? true {
            try? await Task.sleep(for: .milliseconds(150))
        }
        return ExitStore.shared?.database ?? ExitDatabase(platforms: [])
    }
}

/// WatchConnectivity's answer closure may be called from any thread, but isn't marked so.
private struct Reply: @unchecked Sendable {
    let send: (Data) -> Void
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in self.update() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched to another watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            self.lastSent = nil
            WCSession.default.activate()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            // Installed just now, or again: it knows nothing yet.
            self.lastSent = nil
            self.update()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        let reply = Reply(send: replyHandler)
        Task { @MainActor in self.receive(messageData) { reply.send($0) } }
    }

    /// Sent while the phone was out of reach, and delivered now.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let data = userInfo["request"] as? Data else { return }
        Task { @MainActor in self.receive(data) { _ in } }
    }
}

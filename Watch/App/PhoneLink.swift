import Foundation
import TransitKit
@preconcurrency import WatchConnectivity

/// The watch's side of the link to Flink on the iPhone.
@MainActor
final class PhoneLink: NSObject {
    static let shared = PhoneLink()

    func start() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Asks the iPhone to do something. Nil when it can't be reached: the request then waits and is
    /// delivered once it can.
    func ask(_ request: WatchRequest) async -> WatchReply? {
        guard let data = try? JSONEncoder().encode(request) else { return nil }
        let session = WCSession.default
        // Just launched: the connection to the phone is being set up.
        for _ in 0..<15 where session.activationState != .activated { try? await Task.sleep(for: .milliseconds(200)) }
        guard session.activationState == .activated else { return nil }
        if session.isReachable, let answer = await Self.send(data) {
            return try? JSONDecoder().decode(WatchReply.self, from: answer)
        }
        session.transferUserInfo(["request": data])
        return nil
    }

    /// Outside the main actor: the answer comes on a thread of the system's choice.
    nonisolated private static func send(_ data: Data) async -> Data? {
        await withCheckedContinuation { continuation in
            WCSession.default.sendMessageData(data, replyHandler: { @Sendable answer in
                continuation.resume(returning: answer)
            }, errorHandler: { @Sendable _ in
                continuation.resume(returning: nil)
            })
        }
    }

    nonisolated private func take(_ context: [String: Any]) {
        guard let data = context["state"] as? Data, let state = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        Task { @MainActor in WatchStore.shared.receive(state) }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        // The latest state, also when it arrived while the app wasn't running.
        take(session.receivedApplicationContext)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        take(applicationContext)
    }
}

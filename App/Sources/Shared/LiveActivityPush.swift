@preconcurrency import ActivityKit
import Foundation
import TransitKit

/// Keeps the push server in step with the Live Activities: it learns each activity's push token,
/// so it can update the countdown while Flink sleeps, and the token that lets it start one.
@MainActor
enum LiveActivityPush {
    private static var observed = Set<String>()
    private static var started = false

    /// Call once at launch.
    static func start() {
        guard !started else { return }
        started = true
        if #available(iOS 17.2, *) {
            Task {
                for await token in Activity<TripActivityAttributes>.pushToStartTokenUpdates {
                    PushStore.shared.didReceive(startToken: token)
                }
            }
            // Activities the server started while the app was closed.
            Task {
                for await activity in Activity<TripActivityAttributes>.activityUpdates { observe(activity) }
            }
        }
        for activity in Activity<TripActivityAttributes>.activities { observe(activity) }
    }

    /// Sends the current token of every running activity again. The server refuses a token for a trip it
    /// doesn't know yet, and iOS hands the token over only once, so this heals a registration that was lost.
    static func resync() async {
        for activity in Activity<TripActivityAttributes>.activities {
            guard let watchId = activity.attributes.watchId, let token = activity.pushToken else { continue }
            await PushStore.shared.register(activityToken: token, watchId: watchId,
                                            destination: activity.attributes.destination,
                                            state: activity.content.state)
        }
    }

    static func observe(_ activity: Activity<TripActivityAttributes>) {
        guard observed.insert(activity.id).inserted, activity.attributes.watchId != nil else { return }
        Task {
            for await token in activity.pushTokenUpdates {
                guard let watchId = activity.attributes.watchId else { return }
                await PushStore.shared.register(activityToken: token, watchId: watchId,
                                                destination: activity.attributes.destination,
                                                state: activity.content.state)
            }
        }
    }
}

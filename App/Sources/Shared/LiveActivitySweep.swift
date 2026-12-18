@preconcurrency import ActivityKit
import Foundation
import TransitKit

/// Ends Live Activities whose trip is over. iOS keeps an activity on the lock screen for hours unless
/// the app (or the push server) ends it, and the app isn't always woken at the right time, so this
/// runs whenever Flink opens or is woken in the background.
@MainActor
enum LiveActivitySweep {
    /// How long after arrival a followed trip lingers, to show that it arrived.
    static let tripGrace: TimeInterval = 5 * 60
    /// How long after its first ride left a "leave now" countdown stays.
    static let leaveGrace: TimeInterval = 60

    static func run(now: Date = .now) async {
        for activity in Activity<TripActivityAttributes>.activities {
            let state = activity.content.state
            let over: Date
            if activity.attributes.leaveNow {
                over = (state.rides.first?.departure ?? state.leaveAt).addingTimeInterval(leaveGrace)
            } else {
                over = state.arrival.addingTimeInterval(tripGrace)
            }
            if now > over { await activity.end(nil, dismissalPolicy: .immediate) }
            // Anything older than iOS would show anyway: a stale one that nothing has updated for hours.
            else if activity.activityState == .stale, now > over.addingTimeInterval(60 * 60) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}

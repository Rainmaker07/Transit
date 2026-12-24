@preconcurrency import ActivityKit
import Foundation
import TransitKit
import UIKit

/// "Leave in 12 min" on the lock screen for the next commute trip or shift, from an hour before
/// leaving until its first ride has left. Started when Flink is open (iOS only lets apps start
/// Live Activities then) and kept up to date by the commute checks, also in the background.
@MainActor
enum LeaveNowActivity {
    static let settingKey = "leaveNowActivity"
    static var enabled: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }
    /// How long before leaving the countdown appears.
    static let lead: TimeInterval = 60 * 60

    static func refresh(plan: CommutePlan, journey: Journey?, speed: WalkingSpeed, now: Date = .now) async {
        let ours = Activity<TripActivityAttributes>.activities.filter(\.attributes.leaveNow)
        guard enabled, let journey else { await endAll(); return }
        let state = TripActivityAttributes.ContentState(journey: journey, speed: speed, hints: [:], exits: [:], now: now)
        let firstDeparture = state.rides.first?.departure ?? state.leaveAt
        let showing = state.leaveAt.timeIntervalSince(now) <= lead && firstDeparture > now
        guard showing else { await endAll(); return }
        let content = ActivityContent(state: state, staleDate: state.nextChange(after: now)?.addingTimeInterval(1) ?? firstDeparture.addingTimeInterval(60))
        let watchId = PushProtocol.Watch.id(for: journey, kind: .commute)
        // The server updates a countdown by its connection, so another connection needs a new one. iOS
        // only starts one while Flink is open; in the background the old one is updated instead.
        let current = ours.first { $0.attributes.destination == plan.name && $0.attributes.watchId == watchId }
            ?? (UIApplication.shared.applicationState == .active ? nil : ours.first { $0.attributes.destination == plan.name })
        if let current {
            await current.update(content)
            for other in ours where other.id != current.id { await other.end(nil, dismissalPolicy: .immediate) }
            return
        }
        // Not over a trip the user is following, and only where Live Activities are allowed.
        guard Activity<TripActivityAttributes>.activities.allSatisfy(\.attributes.leaveNow),
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        await endAll()
        let attributes = TripActivityAttributes(destination: plan.name, leaveNow: true,
                                                watchId: watchId)
        if let activity = try? Activity.request(attributes: attributes, content: content,
                                                pushType: PushStore.shared.isActive ? .token : nil) {
            LiveActivityPush.observe(activity)
        }
    }

    /// Takes away the countdown of a plan that was deleted or changed.
    static func end(planNamed name: String) async {
        for activity in Activity<TripActivityAttributes>.activities
        where activity.attributes.leaveNow && activity.attributes.destination == name {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    static func endAll() async {
        for activity in Activity<TripActivityAttributes>.activities where activity.attributes.leaveNow {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

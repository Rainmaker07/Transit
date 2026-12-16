import Foundation
import TransitKit
import WidgetKit

/// Settings the app shares with its widgets through the App Group `group.de.rainmaker07.transit`.
/// Without the capability (Debug builds, free Apple IDs) the suite is private to each process, so
/// the widgets simply fall back to their defaults.
enum AppGroup {
    static let id = "group.de.rainmaker07.transit"
    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }

    private static let vbbKey = "vbbOnly"
    private static let fromKey = "widgetFrom"
    private static let toKey = "widgetTo"

    /// Whether express trains are left out; the same switch as in Settings.
    static var vbbOnly: Bool { defaults.object(forKey: vbbKey) as? Bool ?? true }

    /// The first commute's stops, as "id|name", for the Connection widget's defaults.
    static var commuteFrom: String? { defaults.string(forKey: fromKey) }
    static var commuteTo: String? { defaults.string(forKey: toKey) }

    /// Called by the app: copies what the widgets need and refreshes them when it changed.
    static func publish(vbbOnly: Bool, plans: [CommutePlan]) {
        let shared = defaults
        let plan = plans.first { $0.from.kind != .location && $0.to.kind != .location }
        let from = plan.map { "\($0.from.id)|\($0.from.name)" }
        let to = plan.map { "\($0.to.id)|\($0.to.name)" }
        let changed = shared.object(forKey: vbbKey) as? Bool != vbbOnly
            || shared.string(forKey: fromKey) != from || shared.string(forKey: toKey) != to
        shared.set(vbbOnly, forKey: vbbKey)
        shared.set(from, forKey: fromKey)
        shared.set(to, forKey: toKey)
        if changed { WidgetCenter.shared.reloadAllTimelines() }
    }
}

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
    private static let settingsKey = "searchSettings"
    private static let fromKey = "widgetFrom"
    private static let toKey = "widgetTo"

    /// How the user travels, as set in the app: walking speed, step-free, without express trains.
    static var search: SearchSettings {
        if let data = defaults.data(forKey: settingsKey), let saved = try? JSONDecoder().decode(SearchSettings.self, from: data) { return saved }
        // Published by an earlier version of the app.
        return SearchSettings(vbbOnly: defaults.object(forKey: vbbKey) as? Bool ?? true)
    }

    /// The first commute's stops, as "id|name", for the Connection widget's defaults.
    static var commuteFrom: String? { defaults.string(forKey: fromKey) }
    static var commuteTo: String? { defaults.string(forKey: toKey) }

    /// Called by the app: copies what the widgets need and refreshes them when it changed.
    static func publish(settings: SearchSettings, plans: [CommutePlan]) {
        let shared = defaults
        let plan = plans.first { $0.from.kind != .location && $0.to.kind != .location }
        let from = plan.map { "\($0.from.id)|\($0.from.name)" }
        let to = plan.map { "\($0.to.id)|\($0.to.name)" }
        let changed = search != settings
            || shared.string(forKey: fromKey) != from || shared.string(forKey: toKey) != to
        if let data = try? JSONEncoder().encode(settings) { shared.set(data, forKey: settingsKey) }
        shared.set(from, forKey: fromKey)
        shared.set(to, forKey: toKey)
        if changed { WidgetCenter.shared.reloadAllTimelines() }
    }
}

import Foundation
import TransitKit

/// The last connection search for each pair of places, kept in memory for a short while, so the same
/// search shows its previous answer at once while the new one loads.
@MainActor
enum JourneyCache {
    struct Entry {
        var journeys: [Journey]
        var earlierRef: String?
        var laterRef: String?
        var at: Date
    }

    private static var entries: [String: Entry] = [:]
    static let keepFor: TimeInterval = 20 * 60

    static func key(from: Place, to: Place, excluded: Set<Product>, preferences: ConnectionPreferences) -> String {
        var hasher = Hasher()
        hasher.combine(preferences)
        let excludedKey = excluded.map(\.rawValue).sorted().joined(separator: ",")
        return "\(placeKey(from))>\(placeKey(to))|\(excludedKey)|\(hasher.finalize())"
    }

    /// Current Location is a different place each time you move, so it includes where it is, to about 100 m.
    private static func placeKey(_ place: Place) -> String {
        var key = PlaceRanking.usageKey(place)
        if !place.isStop, let c = place.coordinate { key += String(format: "@%.3f,%.3f", c.latitude, c.longitude) }
        return key
    }

    /// The saved connections that haven't left yet, or nil when there are none worth showing.
    static func saved(for key: String, now: Date = .now) -> Entry? {
        guard var entry = entries[key], now.timeIntervalSince(entry.at) < keepFor else { return nil }
        entry.journeys = entry.journeys.filter { ($0.departure ?? .distantFuture) > now.addingTimeInterval(-60) }
        return entry.journeys.isEmpty ? nil : entry
    }

    static func store(_ response: (journeys: [Journey], earlier: String?, later: String?), for key: String) {
        guard !response.journeys.isEmpty else { return }
        entries[key] = Entry(journeys: response.journeys, earlierRef: response.earlier, laterRef: response.later, at: .now)
        if entries.count > 12, let oldest = entries.min(by: { $0.value.at < $1.value.at })?.key { entries[oldest] = nil }
    }
}

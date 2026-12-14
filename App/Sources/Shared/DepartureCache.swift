import Foundation
import TransitKit

/// Remembers departures and nearby stops for a few minutes, so switching tabs shows them at once
/// and only reloads when they are getting old.
@MainActor
enum DepartureCache {
    private static var departures: [String: (items: [Departure], at: Date)] = [:]
    private static var nearbyStops: [String: (items: [Place], at: Date)] = [:]

    /// Shown while newer data loads, up to this age.
    static let keepFor: TimeInterval = 15 * 60
    /// Not reloaded at all when younger than this.
    static let freshFor: TimeInterval = 90

    static func departures(for stopId: String) -> (items: [Departure], age: TimeInterval)? {
        guard let hit = departures[stopId], Date.now.timeIntervalSince(hit.at) < keepFor else { return nil }
        return (hit.items, Date.now.timeIntervalSince(hit.at))
    }

    static func store(_ items: [Departure], for stopId: String) {
        departures[stopId] = (items, .now)
    }

    static func nearby(near c: Coordinate) -> (items: [Place], age: TimeInterval)? {
        guard let hit = nearbyStops[key(c)], Date.now.timeIntervalSince(hit.at) < 30 * 60 else { return nil }
        return (hit.items, Date.now.timeIntervalSince(hit.at))
    }

    static func store(nearby items: [Place], near c: Coordinate) {
        nearbyStops[key(c)] = (items, .now)
    }

    /// About 100 m cells.
    private static func key(_ c: Coordinate) -> String { String(format: "%.3f,%.3f", c.latitude, c.longitude) }
}

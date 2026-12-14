import Foundation

/// A line the user rides often, and the stop they usually board it at.
public struct UsualLine: Hashable, Sendable {
    public var name: String
    public var product: Product?
    public var stopId: String
    public var stopName: String
    public var rides: Int
}

public enum UsualLines {
    /// Lines ridden at least `minRides` times in the last `days` days, most ridden first, with the
    /// stop they were boarded at most often. Rides without a stop id are left out.
    public static func find(in trips: [TakenTrip], now: Date = .now, days: Int = 60,
                            minRides: Int = 3, limit: Int = 5) -> [UsualLine] {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        var counts: [String: (product: Product?, rides: Int, stops: [String: (name: String, count: Int)])] = [:]
        for trip in trips where trip.departure >= since {
            for ride in trip.rides {
                guard let line = ride.lineName, let stopId = ride.originId else { continue }
                let key = line.replacingOccurrences(of: " ", with: "")
                var entry = counts[key] ?? (ride.product, 0, [:])
                entry.rides += 1
                entry.stops[stopId] = (ride.origin, (entry.stops[stopId]?.count ?? 0) + 1)
                counts[key] = entry
            }
        }
        return counts
            .filter { $0.value.rides >= minRides }
            .compactMap { name, entry -> UsualLine? in
                guard let stop = entry.stops.max(by: { $0.value.count < $1.value.count }) else { return nil }
                return UsualLine(name: name, product: entry.product, stopId: stop.key, stopName: stop.value.name, rides: entry.rides)
            }
            .sorted { $0.rides != $1.rides ? $0.rides > $1.rides : $0.name < $1.name }
            .prefix(limit)
            .map { $0 }
    }

    /// The notices of `disruptions` that concern one of the lines.
    public static func relevant(_ disruptions: [Disruption], to lines: [UsualLine]) -> [Disruption] {
        let names = Set(lines.map { $0.name.uppercased() })
        return disruptions.filter { d in d.lines.contains { names.contains($0.replacingOccurrences(of: " ", with: "").uppercased()) } }
    }
}

import Foundation

/// How often a ride's line runs, and the run after the one in the trip.
public struct LegService: Hashable, Sendable {
    /// Shortest and longest gap between runs, in whole minutes.
    public var minInterval: Int?
    public var maxInterval: Int?
    /// The next run of the same line in the same direction from the same stop.
    public var next: Departure?

    public init(minInterval: Int? = nil, maxInterval: Int? = nil, next: Departure? = nil) {
        self.minInterval = minInterval
        self.maxInterval = maxInterval
        self.next = next
    }

    public var isEmpty: Bool { minInterval == nil && next == nil }

    /// "every 10 min" or "every 5–10 min".
    public var frequencyText: String? {
        guard let low = minInterval else { return nil }
        guard let high = maxInterval, high > low else { return "every \(low) min" }
        return "every \(low)–\(high) min"
    }

    /// Works out the service of `leg` from what the journey brought along (cycle, alternatives),
    /// filling gaps from a departure board of the leg's first stop.
    public static func of(_ leg: Leg, departures: [Departure] = []) -> LegService {
        guard leg.isTransit, let lineName = leg.line?.name,
              let own = leg.plannedDeparture ?? leg.departure else { return LegService() }

        let candidates = ((leg.alternatives ?? []) + departures).filter { departure in
            departure.line?.name == lineName
                && departure.tripId != leg.tripId
                && !departure.cancelled
                && sameDirection(departure.direction, leg.direction)
        }
        // The same run can come from both sources: keep one per planned time.
        var seen = Set<TimeInterval>()
        let times = candidates
            .compactMap { departure -> (Date, Departure)? in
                guard let planned = departure.plannedWhen ?? departure.when else { return nil }
                return (planned, departure)
            }
            .sorted { $0.0 < $1.0 }
            .filter { seen.insert($0.0.timeIntervalSince1970).inserted }

        var service = LegService()
        service.next = times.first { $0.0.timeIntervalSince(own) > 30 }?.1

        if let cycle = leg.cycle, let low = cycle.min, low > 0 {
            service.minInterval = Int((Double(low) / 60).rounded())
            service.maxInterval = cycle.max.map { Int((Double($0) / 60).rounded()) }
        } else {
            // Gaps between the runs around this one, within an hour either side.
            var all = times.map(\.0).filter { abs($0.timeIntervalSince(own)) <= 3600 }
            if !all.contains(where: { abs($0.timeIntervalSince(own)) < 30 }) { all.append(own) }
            all.sort()
            let gaps = zip(all, all.dropFirst())
                .map { Int(($1.timeIntervalSince($0) / 60).rounded()) }
                .filter { $0 > 0 }
            if let low = gaps.min(), let high = gaps.max() {
                service.minInterval = low
                service.maxInterval = high
            }
        }
        return service
    }

    /// Directions are spelled alike in journeys and on departure boards, apart from extras such as
    /// "(Berlin)"; a missing direction matches anything.
    static func sameDirection(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return true }
        let x = normalize(a), y = normalize(b)
        return x == y || x.hasPrefix(y) || y.hasPrefix(x)
    }

    private static func normalize(_ name: String) -> String {
        name.replacingOccurrences(of: "(Berlin)", with: "")
            .replacingOccurrences(of: "Berlin, ", with: "")
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
    }
}

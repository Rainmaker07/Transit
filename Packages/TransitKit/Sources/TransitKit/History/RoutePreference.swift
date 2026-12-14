import Foundation

/// How closely a connection matches what the user took before between the same two places.
public struct LearnedPreference: Equatable, Sendable {
    /// Earlier trips between the same places that used exactly these lines in this order.
    public var sameTrips: Int
    /// Rides of this connection (same line between the same two stops) taken in earlier trips
    /// between the same places, counted over all of them.
    public var matchedRides: Int

    public var score: Int { sameTrips * 10 + matchedRides }
    public var isUsual: Bool { sameTrips >= 1 }

    /// "You usually take this", "You took this 2×", "You often take this line here".
    public var tag: String? {
        if sameTrips >= 3 { return "You usually take this" }
        if sameTrips == 2 { return "You took this 2×" }
        if sameTrips == 1 { return "You took this before" }
        if matchedRides > 0 { return "Part of your usual way" }
        return nil
    }
}

public enum LearnedRoutes {
    static func lineKey(_ name: String?) -> String {
        (name ?? "").uppercased().replacingOccurrences(of: " ", with: "")
    }

    struct Ride: Hashable, Sendable {
        var line: String
        var from: String
        var to: String
    }

    /// Earlier trips boiled down to station keys and lines once, so ranking a page of connections
    /// doesn't normalise every station name of every trip again.
    public struct Index: Sendable {
        struct Entry: Sendable {
            var lines: [String]
            var rides: Set<Ride>
        }
        /// By "start|end" station keys.
        var byEnds: [String: [Entry]] = [:]

        public init(trips: [TakenTrip]) {
            for trip in trips {
                let taken = trip.rides
                guard let a = taken.first, let b = taken.last else { continue }
                let key = StationName.key(a.origin) + "|" + StationName.key(b.destination)
                byEnds[key, default: []].append(Entry(
                    lines: taken.map { lineKey($0.lineName) },
                    rides: Set(taken.map { Ride(line: lineKey($0.lineName), from: StationName.key($0.origin), to: StationName.key($0.destination)) })))
            }
        }
    }

    /// What earlier trips between the same two stations say about this connection; nil without any.
    public static func preference(for journey: Journey, in trips: [TakenTrip]) -> LearnedPreference? {
        preference(for: journey, in: Index(trips: trips))
    }

    public static func preference(for journey: Journey, in index: Index) -> LearnedPreference? {
        let legs = journey.transitLegs
        guard let first = legs.first, let last = legs.last,
              let entries = index.byEnds[StationName.key(first.origin.name) + "|" + StationName.key(last.destination.name)],
              !entries.isEmpty else { return nil }
        let lines = legs.map { lineKey($0.line?.name) }
        let rides = legs.map { Ride(line: lineKey($0.line?.name), from: StationName.key($0.origin.name), to: StationName.key($0.destination.name)) }
        var same = 0
        var matched = 0
        for entry in entries {
            if entry.lines == lines { same += 1 }
            matched += rides.filter(entry.rides.contains).count
        }
        let result = LearnedPreference(sameTrips: same, matchedRides: matched)
        return result.score > 0 ? result : nil
    }
}

/// Orders connections by what the user asked for: less walking in rain, and what they took before.
public enum JourneyRanking {
    /// Wet minutes of walking in a journey.
    /// Each walk is measured with the forecast `local` gives for where it starts, else with `forecast`.
    public static func rainMinutes(_ journey: Journey, forecast: Forecast, local: (Leg) -> Forecast? = { _ in nil }) -> Double {
        journey.legs.filter(\.walking).reduce(0) { total, leg in
            guard let start = leg.departure ?? leg.plannedDeparture, let end = leg.arrival ?? leg.plannedArrival else { return total }
            return total + (local(leg) ?? forecast).wetMinutes(from: start, to: end)
        }
    }

    /// Minutes of walking where ice or snow is likely, each walk judged by the weather where and when it happens.
    public static func riskyWalkMinutes(_ journey: Journey, forecast: (Leg) -> Forecast, alerts: (Leg) -> [WinterAlert]) -> Double {
        journey.legs.filter(\.walking).reduce(0) { total, leg in
            guard let start = leg.departure ?? leg.plannedDeparture, let end = leg.arrival ?? leg.plannedArrival else { return total }
            let advice = forecast(leg).groundAdvice(at: start, alerts: alerts(leg))
            return advice.risk == .none ? total : total + max(0, end.timeIntervalSince(start)) / 60
        }
    }

    /// Without rain or learned connections the order stays as it is. Connections far slower than the
    /// fastest keep behind the others, so a long detour never wins for being dry.
    public static func order(_ journeys: [Journey], rainMinutes: [String: Double]?,
                             learned: [String: LearnedPreference], learnedFirst: Bool) -> [Journey] {
        let wet = rainMinutes.map { $0.values.contains { $0 >= 1 } } ?? false
        let useLearned = learnedFirst && !learned.isEmpty
        guard wet || useLearned else { return journeys }
        let fastest = journeys.compactMap(\.duration).min() ?? 0
        func slow(_ j: Journey) -> Bool { (j.duration ?? 0) > fastest * 1.5 + 600 }
        func rainKey(_ j: Journey) -> Int {
            guard wet else { return 0 }
            if slow(j) { return 1_000_000 }
            return Int((rainMinutes?[j.id] ?? 0).rounded())
        }
        func learnedKey(_ j: Journey) -> Int { useLearned ? -(learned[j.id]?.score ?? 0) : 0 }
        return journeys.enumerated()
            .sorted { a, b in
                let (ra, rb) = (rainKey(a.element), rainKey(b.element))
                if ra != rb { return ra < rb }
                let (la, lb) = (learnedKey(a.element), learnedKey(b.element))
                if la != lb { return la < lb }
                return a.offset < b.offset
            }
            .map(\.element)
    }
}

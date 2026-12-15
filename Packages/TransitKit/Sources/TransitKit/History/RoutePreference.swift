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

/// Orders connections: arrival first, then travel time, walking, changes, weather and what the user took before.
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

    // MARK: Order

    /// What each part of a connection is worth, in minutes of arrival. Lower costs come first.
    public enum Weight {
        /// Arriving a minute later (or, for "arrive by", leaving a minute earlier): the main rule.
        public static let priority = 1.0
        /// A minute on the way, from leaving to arriving.
        public static let travel = 0.4
        /// A minute of walking, at the user's speed.
        public static let walking = 0.25
        /// A change between rides.
        public static let change = 3.0
        /// A minute of walking in rain, or on ice or snow, on top of the walking minute.
        public static let weather = 0.75
        /// The connection the user took before between the same two places.
        public static let tookBefore = 3.0
        /// A connection that shares at least one ride with one taken before.
        public static let partOfUsual = 1.0
    }

    /// Why a connection is where it is in the list: each part of its cost, in minutes.
    public struct Score: Equatable, Sendable {
        /// Minutes it arrives after the earliest connection (or, for "arrive by", leaves before the latest).
        public var priority: Double = 0
        public var travel: Double = 0
        public var walking: Double = 0
        public var changes: Double = 0
        public var weather: Double = 0
        /// Negative: a credit.
        public var learned: Double = 0
        /// A cancelled ride puts the connection after all others.
        public var cancelled = false

        /// The measured amounts behind the parts.
        public var priorityMinutes: Double = 0
        public var travelMinutes: Double = 0
        public var walkingMinutes: Double = 0
        public var changeCount = 0
        public var weatherMinutes: Double = 0
        public var learnedTag: String?

        public var total: Double { priority + travel + walking + changes + weather + learned }
    }

    /// Minutes of walking in a journey: each walk from its times, else from its distance at about 80 m a minute.
    public static func walkingMinutes(_ journey: Journey) -> Double {
        journey.legs.filter(\.walking).reduce(0) { total, leg in
            if let start = leg.departure ?? leg.plannedDeparture, let end = leg.arrival ?? leg.plannedArrival {
                return total + max(0, end.timeIntervalSince(start)) / 60
            }
            return total + Double(leg.distance ?? 0) / 80
        }
    }

    /// Each connection's cost, by journey id.
    /// - Parameters:
    ///   - weatherMinutes: minutes walking in rain or on ice per journey, when those options are on.
    ///   - arriveBy: for "arrive by" searches the latest departure leads instead of the earliest arrival.
    public static func scores(_ journeys: [Journey], weatherMinutes: [String: Double]? = nil,
                              learned: [String: LearnedPreference] = [:], learnedFirst: Bool = true,
                              arriveBy: Bool = false) -> [String: Score] {
        func arrival(_ j: Journey) -> Date? { j.arrival ?? j.plannedArrival }
        func departure(_ j: Journey) -> Date? { j.departure ?? j.plannedDeparture }
        let running = journeys.filter { !$0.legs.contains(where: \.cancelled) }
        let base = running.isEmpty ? journeys : running
        let earliestArrival = base.compactMap(arrival).min()
        let latestDeparture = base.compactMap(departure).max()
        var result: [String: Score] = [:]
        for journey in journeys {
            var score = Score()
            if arriveBy {
                if let latest = latestDeparture, let d = departure(journey) { score.priorityMinutes = latest.timeIntervalSince(d) / 60 }
            } else if let earliest = earliestArrival, let a = arrival(journey) {
                score.priorityMinutes = a.timeIntervalSince(earliest) / 60
            }
            if let d = departure(journey), let a = arrival(journey) { score.travelMinutes = max(0, a.timeIntervalSince(d)) / 60 }
            score.walkingMinutes = walkingMinutes(journey)
            score.changeCount = journey.transfers
            score.weatherMinutes = weatherMinutes?[journey.id] ?? 0
            score.priority = Weight.priority * score.priorityMinutes
            score.travel = Weight.travel * score.travelMinutes
            score.walking = Weight.walking * score.walkingMinutes
            score.changes = Weight.change * Double(score.changeCount)
            score.weather = Weight.weather * score.weatherMinutes
            if learnedFirst, let pref = learned[journey.id] {
                if pref.isUsual {
                    score.learned = -Weight.tookBefore
                } else if pref.score > 0 {
                    score.learned = -Weight.partOfUsual
                }
                score.learnedTag = pref.tag
            }
            score.cancelled = journey.legs.contains(where: \.cancelled)
            result[journey.id] = score
        }
        return result
    }

    /// Connections by cost, lowest first; ones with a cancelled ride after all others. On a tie the
    /// shorter trip goes first, then the timetable service's order.
    public static func order(_ journeys: [Journey], weatherMinutes: [String: Double]? = nil,
                             learned: [String: LearnedPreference] = [:], learnedFirst: Bool = true,
                             arriveBy: Bool = false) -> [Journey] {
        let scores = scores(journeys, weatherMinutes: weatherMinutes, learned: learned,
                            learnedFirst: learnedFirst, arriveBy: arriveBy)
        return journeys.enumerated().sorted { a, b in
            let (x, y) = (scores[a.element.id] ?? Score(), scores[b.element.id] ?? Score())
            if x.cancelled != y.cancelled { return !x.cancelled }
            // Costs are compared to a tenth of a minute; on a tie the shorter trip goes first.
            let (cx, cy) = ((x.total * 10).rounded(), (y.total * 10).rounded())
            if cx != cy { return cx < cy }
            if x.travelMinutes != y.travelMinutes { return x.travelMinutes < y.travelMinutes }
            return a.offset < b.offset
        }.map(\.element)
    }
}

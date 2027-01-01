import Foundation

/// What the iPhone tells the watch app: your places, the trips coming up and the trip being followed.
/// The watch asks the timetable itself, so it needs no connections or times from the phone.
public struct WatchState: Codable, Hashable, Sendable {
    /// The trip being followed.
    public struct Trip: Codable, Hashable, Sendable {
        public var token: String
        public var journeyId: String
        public var destination: String
        public var arrival: Date
        /// "Board at the front", by leg index.
        public var hints: [Int: String]
        /// The exit to take at the end of a ride, by leg index.
        public var exits: [Int: String]
        public var walks: AddedWalks?
        /// Whether the iPhone sends this trip's notifications, which iOS passes on to the watch, or the
        /// user turned them off. Otherwise the watch sends its own.
        public var phoneAlerts: Bool
        /// The connection's rides, to find it again when the timetable refuses `token`.
        public var snapshot: JourneySnapshot?

        public init(token: String, journeyId: String, destination: String, arrival: Date, hints: [Int: String] = [:],
                    exits: [Int: String] = [:], walks: AddedWalks? = nil, phoneAlerts: Bool = false,
                    snapshot: JourneySnapshot? = nil) {
            self.snapshot = snapshot
            self.token = token
            self.journeyId = journeyId
            self.destination = destination
            self.arrival = arrival
            self.hints = hints
            self.exits = exits
            self.walks = walks
            self.phoneAlerts = phoneAlerts
        }

        /// How long after its arrival a trip is still shown, as on the iPhone.
        public static let grace: TimeInterval = 5 * 60

        public func isOver(at now: Date = .now) -> Bool { arrival.addingTimeInterval(Self.grace) < now }
    }

    /// A commute trip on a day it runs.
    public struct Upcoming: Codable, Hashable, Sendable {
        public var plan: CommutePlan
        public var due: Date
        public var timing: CommutePlan.Timing

        public init(plan: CommutePlan, due: Date, timing: CommutePlan.Timing) {
            self.plan = plan
            self.due = due
            self.timing = timing
        }
    }

    public var home: Place?
    public var work: Place?
    /// Stops and addresses used lately, most recent first.
    public var recents: [Place] = []
    public var upcoming: [Upcoming] = []
    public var speed: WalkingSpeed = .normal
    public var maxWalkToStop: Int = 2000
    public var vbbOnly = true
    /// Step-free, time to change and the like, for trips that aren't a commute with its own.
    public var preferences: ConnectionPreferences?
    public var trip: Trip?
    /// The user's own exit data, and the exits they prefer.
    public var exitEntries: [PlatformExitInfo] = []
    public var exitPreferences: [String: String] = [:]

    public init() {}

    public var recentStops: [Place] { recents.filter(\.isStop) }

    /// The next trip to show: the commute trip due next, when it is soon, else Home or Work by the time of day.
    public func nextTrip(at now: Date = .now, calendar: Calendar = .current, window: TimeInterval = 12 * 3600)
        -> (from: Place, to: Place, title: String, upcoming: Upcoming?)? {
        let due = upcoming.filter { $0.due > now.addingTimeInterval(-30 * 60) }.min { $0.due < $1.due }
        if let due, due.due.timeIntervalSince(now) < window {
            return (due.plan.from, due.plan.to, due.plan.name, due)
        }
        guard let home, let work else { return nil }
        return calendar.component(.hour, from: now) < 12 ? (home, work, "Work", nil) : (work, home, "Home", nil)
    }

    /// The state as the iPhone sends it. The system refuses more than 256 KB, so a very long list of
    /// own exit data is left out rather than losing everything else with it.
    public func encodedForWatch(limit: Int = 200_000) throws -> Data {
        var state = self
        // The lines of a stop aren't shown on the watch, and take the most room.
        state.recents = recents.map { var place = $0; place.lines = nil; return place }
        state.home?.lines = nil
        state.work?.lines = nil
        let data = try JSONEncoder().encode(state)
        guard data.count > limit else { return data }
        state.exitEntries = []
        return try JSONEncoder().encode(state)
    }
}

/// What the watch asks of the iPhone.
public enum WatchRequest: Codable, Hashable, Sendable {
    /// Follow this journey, as when it is ticked on the iPhone.
    case follow(token: String, walks: AddedWalks?, snapshot: JourneySnapshot? = nil)
    case stop(journeyId: String)
}

public struct WatchReply: Codable, Hashable, Sendable {
    public var done: Bool
    /// Whether the iPhone sends the trip's notifications; see `WatchState.Trip.phoneAlerts`.
    public var phoneAlerts: Bool

    public init(done: Bool, phoneAlerts: Bool) {
        self.done = done
        self.phoneAlerts = phoneAlerts
    }
}

/// One thing to do at a time on a trip: leave, board, get off, walk the last part.
public enum TripStep: Hashable, Sendable {
    /// Leave the start by `at` for the ride with this leg index.
    case leave(leg: Int, at: Date)
    /// Be at the stop for the ride leaving `at`.
    case board(leg: Int, at: Date)
    /// On the ride, until getting off.
    case ride(leg: Int, until: Date)
    /// The walk after the last ride.
    case walk(leg: Int, until: Date)
    case arrived

    public static func current(on journey: Journey, speed: WalkingSpeed, at now: Date = .now) -> TripStep {
        steps(of: journey, speed: speed).first { $0.end.map { $0 > now } ?? true } ?? .arrived
    }

    /// Every step in order, each ending when the next begins.
    public static func steps(of journey: Journey, speed: WalkingSpeed) -> [TripStep] {
        let legs = journey.legs
        var steps: [TripStep] = []
        for index in legs.indices where legs[index].isTransit {
            let leg = legs[index]
            guard let departs = leg.departure ?? leg.plannedDeparture, let arrives = leg.arrival ?? leg.plannedArrival else { continue }
            if steps.isEmpty {
                let walk = TripAlerts.walkTime(legs[..<index], speed: speed)
                if walk > 30 { steps.append(.leave(leg: index, at: departs.addingTimeInterval(-walk))) }
            }
            steps.append(.board(leg: index, at: departs))
            steps.append(.ride(leg: index, until: arrives))
        }
        if let last = legs.last, last.walking, let arrives = journey.arrival {
            steps.append(.walk(leg: legs.count - 1, until: arrives))
        }
        steps.append(.arrived)
        return steps
    }

    /// When the step is over; nil once arrived.
    public var end: Date? {
        switch self {
        case let .leave(_, date), let .board(_, date), let .ride(_, date), let .walk(_, date): return date
        case .arrived: return nil
        }
    }

    public var leg: Int? {
        switch self {
        case let .leave(leg, _), let .board(leg, _), let .ride(leg, _), let .walk(leg, _): return leg
        case .arrived: return nil
        }
    }
}

extension Leg {
    /// How many stops are left until getting off, counting that one; nil without the stops on the way.
    public func stopsLeft(at now: Date = .now) -> Int? {
        guard let stopovers, stopovers.count > 1 else { return nil }
        return stopovers.dropFirst().filter { !$0.cancelled && ($0.arrival ?? $0.plannedArrival ?? $0.bestTime ?? .distantPast) > now }.count
    }
}

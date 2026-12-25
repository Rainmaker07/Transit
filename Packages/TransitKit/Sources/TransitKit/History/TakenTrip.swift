import Foundation

/// A connection the user said they took, kept for the history and its statistics.
public struct TakenTrip: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// The journey this was recorded from, so the same connection isn't recorded twice.
    public var journeyId: String
    public var departure: Date
    public var arrival: Date?
    public var recordedAt: Date
    public var origin: String
    public var destination: String
    public var legs: [TakenLeg]
    /// The user's own note on the trip.
    public var note: String?
    /// Set once the user has changed the trip by hand.
    public var edited: Bool?
    /// Set once the delays were read again after the trip ended, or it was too late to.
    public var delaysSettled: Bool?

    public init(journey: Journey, advice: [Int: LegBoardingAdvice] = [:], recordedAt: Date = .now) {
        id = UUID()
        journeyId = journey.id
        departure = journey.departure ?? recordedAt
        arrival = journey.arrival
        self.recordedAt = recordedAt
        origin = journey.legs.first?.origin.name ?? ""
        destination = journey.legs.last?.destination.name ?? ""
        legs = journey.legs.enumerated().map { index, leg in TakenLeg(leg: leg, advice: advice[index]) }
    }

    static let editedPrefix = "edited:"

    public var rides: [TakenLeg] { legs.filter(\.isTransit) }

    /// Starts and ends still called "Current Location", with where they were when known.
    public var currentLocationEnds: [(leg: Int, isStart: Bool, point: Coordinate?)] {
        var result: [(leg: Int, isStart: Bool, point: Coordinate?)] = []
        for (i, leg) in legs.enumerated() {
            if leg.origin == TakenLeg.currentLocationName { result.append((i, true, leg.originPoint)) }
            if leg.destination == TakenLeg.currentLocationName { result.append((i, false, leg.destinationPoint)) }
        }
        return result
    }

    /// Replaces a "Current Location" by a real place name, and the trip's start and end with it.
    public mutating func rename(leg: Int, isStart: Bool, to name: String) {
        guard legs.indices.contains(leg) else { return }
        if isStart { legs[leg].origin = name } else { legs[leg].destination = name }
        if let first = legs.first { origin = first.origin }
        if let last = legs.last { destination = last.destination }
    }

    /// A stand-in for a position that was never recorded: "Near" the stop the walk leads to or from.
    public func nearbyStopName(leg: Int, isStart: Bool) -> String? {
        let neighbour = isStart ? leg + 1 : leg - 1
        guard legs.indices.contains(neighbour) else { return nil }
        let name = isStart ? legs[neighbour].origin : legs[neighbour].destination
        return name == TakenLeg.currentLocationName ? nil : "Near " + StationName.display(name)
    }

    /// After the legs were changed by hand: the start, end and times follow the first and last leg.
    public mutating func refreshSummary() {
        if let first = legs.first {
            origin = first.origin
            if let start = first.departure { departure = start }
        }
        if let last = legs.last {
            destination = last.destination
            arrival = last.arrival ?? arrival
        }
        edited = true
        // No longer the connection it was recorded from: searching it again must not show it as taken,
        // and following it live must not write the original times over the changes.
        if !journeyId.hasPrefix(Self.editedPrefix) { journeyId = Self.editedPrefix + journeyId }
    }

    /// Whether this is the connection with this id, changed by hand since.
    public func isEdited(from id: String) -> Bool { edited == true && journeyId == Self.editedPrefix + id }

    /// How long after a trip ended its delays can still be read again from the timetable service.
    public static let settleWindow: TimeInterval = 8 * 3600

    /// Whether the delays of this trip should be read again now: it is over, not yet settled, not edited by hand.
    public func needsSettling(at now: Date = .now) -> Bool {
        guard delaysSettled != true, edited != true else { return false }
        let end = legs.last?.arrival ?? arrival ?? departure
        return end < now.addingTimeInterval(-60) && rides.contains { $0.tripId != nil }
    }

    /// Past the window: the timetable no longer knows the trip, so it is left as recorded.
    public func isPastSettleWindow(at now: Date = .now) -> Bool {
        (legs.last?.arrival ?? arrival ?? departure) < now.addingTimeInterval(-Self.settleWindow)
    }

    public var duration: TimeInterval? { arrival.map { $0.timeIntervalSince(departure) } }

    /// Takes the latest times and delays from the same journey, e.g. while following it.
    public mutating func update(from journey: Journey) {
        guard journey.legs.count == legs.count else { return }
        for index in legs.indices where legs[index].isTransit {
            legs[index].update(from: journey.legs[index])
        }
        departure = journey.departure ?? departure
        arrival = journey.arrival ?? arrival
    }

    /// The route by station, from where the first ride starts to where the last one ends
    /// ("Current Location" and street addresses would split the same route).
    public var routeName: String {
        guard let first = rides.first, let last = rides.last else { return "\(origin) → \(destination)" }
        return "\(first.origin) → \(last.destination)"
    }
}

/// One part of a taken trip: a ride or a walk.
public struct TakenLeg: Codable, Hashable, Sendable {
    public var lineName: String?
    public var product: Product?
    public var direction: String?
    public var origin: String
    public var destination: String
    /// Stop ids, for ranking often used stops in search. Missing in trips recorded before 0.4.
    public var originId: String?
    public var destinationId: String?
    public var departure: Date?
    public var arrival: Date?
    public var walking: Bool
    public var distance: Int?
    /// The arrival platform and the exit that was recommended or chosen there.
    public var platformId: String?
    public var exitId: String?
    public var exitName: String?
    public var section: TrainSection?
    public var preferenceKey: String?
    /// Whether the train ran towards the platform's reference end, to place other exits on the train.
    public var travelsTowardsReference: Bool?
    /// The timetable times and the delays as last seen, for reliability. Missing before 0.7.
    public var plannedDeparture: Date?
    public var plannedArrival: Date?
    public var departureDelay: Int?
    public var arrivalDelay: Int?
    public var cancelled: Bool?
    /// The timetable's id of this vehicle run, to read its delays again once the trip is over.
    public var tripId: String?
    /// The run ended early, at or before the stop the user got off at.
    public var endedEarly: EarlyEnd?
    /// Departures of this line that were cancelled while the user waited here, so they left later.
    public var cancelledBefore: [CancelledDeparture]?
    /// The length of the ride in metres, along its route where known. Missing before 0.7.
    public var rideDistance: Int?
    /// The names of the stops the vehicle passed between boarding and getting off. Missing before 0.8
    /// and for rides entered by hand.
    public var passed: [String]?
    /// The route of the ride as points on the map, a few dozen at most. Missing before 0.8.
    public var route: [Coordinate]?
    /// Where the leg starts and ends when that is a place without a stop (the user's position, an
    /// address), so "Current Location" can be replaced by the real address.
    public var originPoint: Coordinate?
    public var destinationPoint: Coordinate?

    /// The name the timetable gives the user's own position.
    public static let currentLocationName = "Current Location"

    /// A leg entered by hand.
    public init(lineName: String?, product: Product?, origin: String, destination: String,
                departure: Date?, arrival: Date?, walking: Bool = false) {
        self.lineName = lineName
        self.product = product
        self.origin = origin
        self.destination = destination
        self.departure = departure
        self.arrival = arrival
        self.walking = walking
    }

    public init(leg: Leg, advice: LegBoardingAdvice? = nil) {
        lineName = leg.line?.name
        product = leg.line?.product
        direction = leg.direction
        origin = leg.origin.name
        destination = leg.destination.name
        originPoint = leg.origin.isStop ? nil : leg.origin.coordinate
        destinationPoint = leg.destination.isStop ? nil : leg.destination.coordinate
        originId = leg.origin.isStop ? leg.origin.id : nil
        destinationId = leg.destination.isStop ? leg.destination.id : nil
        departure = leg.departure ?? leg.plannedDeparture
        arrival = leg.arrival ?? leg.plannedArrival
        walking = leg.walking
        distance = leg.distance
        platformId = advice?.platform.id
        exitId = advice?.recommended?.exit.id
        exitName = advice?.recommended?.exit.name
        section = advice?.recommended?.section
        preferenceKey = advice?.preferenceKey
        travelsTowardsReference = advice?.travelsTowardsReference
        plannedDeparture = leg.plannedDeparture
        plannedArrival = leg.plannedArrival
        departureDelay = leg.departureDelay
        arrivalDelay = leg.arrivalDelay
        cancelled = leg.cancelled
        tripId = leg.walking ? nil : leg.tripId
        endedEarly = leg.walking ? nil : Self.earlyEnd(of: leg)
        rideDistance = leg.walking ? nil : Self.length(of: leg)
        if !leg.walking {
            let line = leg.polyline.flatMap { $0.count > 1 ? $0 : nil } ?? leg.stopovers?.compactMap(\.stop.coordinate)
            if let line, line.count > 1 { route = Self.sampled(line, max: 60) }
        }
        if !leg.walking, let stopovers = leg.stopovers, stopovers.count > 2 {
            passed = stopovers.dropFirst().dropLast().map(\.stop.name)
        }
    }

    /// At most `max` points of a route, spread evenly, keeping the first and the last.
    static func sampled(_ points: [Coordinate], max: Int) -> [Coordinate] {
        guard points.count > max, max > 2 else { return points }
        let step = Double(points.count - 1) / Double(max - 1)
        return (0..<max).map { points[Int((Double($0) * step).rounded())] }
    }

    /// Takes the latest times and delays of the same ride.
    public mutating func update(from leg: Leg) {
        departure = leg.departure ?? leg.plannedDeparture ?? departure
        arrival = leg.arrival ?? leg.plannedArrival ?? arrival
        plannedDeparture = leg.plannedDeparture ?? plannedDeparture
        plannedArrival = leg.plannedArrival ?? plannedArrival
        departureDelay = leg.departureDelay ?? departureDelay
        arrivalDelay = leg.arrivalDelay ?? arrivalDelay
        cancelled = leg.cancelled
        tripId = tripId ?? leg.tripId
        if leg.stopovers != nil { endedEarly = Self.earlyEnd(of: leg) }
    }

    static func earlyEnd(of leg: Leg) -> EarlyEnd? {
        RideDisruptions.earlyEnd(stopovers: leg.stopovers, destinationId: leg.destination.isStop ? leg.destination.id : nil,
                                 destinationName: leg.destination.name)
    }

    /// Metres along the route: the polyline, else the stops, else a straight line with a detour.
    static func length(of leg: Leg) -> Int? {
        func along(_ points: [Coordinate]) -> Double {
            zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        }
        if let polyline = leg.polyline, polyline.count > 1 { return Int(along(polyline)) }
        if let points = leg.stopovers?.compactMap(\.stop.coordinate), points.count > 1 { return Int(along(points)) }
        if let a = leg.origin.coordinate, let b = leg.destination.coordinate { return Int(a.distance(to: b) * 1.25) }
        return nil
    }

    /// Where on the train an exit of the arrival platform is, as on the day of the trip.
    public func option(for exit: PlatformExit) -> BoardingOption? {
        guard let travelsTowardsReference else { return nil }
        return BoardingOption(exit: exit, positionAlongTrain: travelsTowardsReference ? exit.position : 1 - exit.position)
    }

    public var isTransit: Bool { !walking && lineName != nil }

    public var duration: TimeInterval? {
        guard let departure, let arrival else { return nil }
        return arrival.timeIntervalSince(departure)
    }
}

/// Counts over the taken trips.
public struct TripStats: Sendable {
    public struct Count<Key: Hashable & Sendable>: Hashable, Sendable {
        public var key: Key
        public var count: Int
    }

    public struct LineKey: Hashable, Sendable {
        public var name: String
        public var product: Product?
    }

    public var trips: Int
    public var rides: Int
    public var timeOnBoard: TimeInterval
    public var tripsThisMonth: Int
    /// Most used first.
    public var modes: [Count<Product>]
    public var lines: [Count<LineKey>]
    public var routes: [Count<String>]
    public var stations: [Count<String>]

    public init(trips: [TakenTrip], now: Date = .now, calendar: Calendar = .current) {
        let rides = trips.flatMap(\.rides)
        self.trips = trips.count
        self.rides = rides.count
        timeOnBoard = rides.compactMap(\.duration).reduce(0, +)
        tripsThisMonth = trips.filter { calendar.isDate($0.departure, equalTo: now, toGranularity: .month) }.count
        modes = Self.ranked(rides.compactMap(\.product))
        lines = Self.ranked(rides.compactMap { ride in ride.lineName.map { LineKey(name: $0, product: ride.product) } })
        routes = Self.ranked(trips.map(\.routeName))
        // A station counts once per trip, also when you change there.
        var perTrip: [String] = []
        var names: [String: String] = [:]
        for trip in trips {
            var seen = Set<String>()
            for ride in trip.rides {
                for name in [ride.origin, ride.destination] {
                    let key = StationName.key(name)
                    if names[key] == nil { names[key] = name }
                    if seen.insert(key).inserted { perTrip.append(key) }
                }
            }
        }
        stations = Self.ranked(perTrip).map { Count(key: names[$0.key] ?? $0.key, count: $0.count) }
    }

    /// The most used line of a mode, e.g. the most used bus.
    public func topLine(of product: Product) -> Count<LineKey>? {
        lines.first { $0.key.product == product }
    }

    static func ranked<Key: Hashable & Sendable>(_ values: [Key]) -> [Count<Key>] {
        var counts: [Key: Int] = [:]
        var firstSeen: [Key: Int] = [:]
        for (index, value) in values.enumerated() {
            counts[value, default: 0] += 1
            if firstSeen[value] == nil { firstSeen[value] = index }
        }
        return counts
            .map { Count(key: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : firstSeen[$0.key]! < firstSeen[$1.key]! }
    }
}

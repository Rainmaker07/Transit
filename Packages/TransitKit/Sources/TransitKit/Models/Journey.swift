import Foundation

public struct Stopover: Codable, Hashable, Sendable {
    public var stop: Place
    public var arrival: Date?
    public var plannedArrival: Date?
    public var departure: Date?
    public var plannedDeparture: Date?
    public var arrivalPlatform: String?
    public var departurePlatform: String?
    public var cancelled: Bool
    /// Seconds late at this stop, from the live data; nil without it.
    public var arrivalDelay: Int?
    public var departureDelay: Int?
    /// How full the vehicle is expected to be from this stop, when the timetable says.
    public var loadFactor: String?

    public var bestTime: Date? { departure ?? arrival ?? plannedDeparture ?? plannedArrival }
    public var plannedTime: Date? { plannedDeparture ?? plannedArrival ?? departure ?? arrival }

    /// Seconds late here, from the live data; nil without it.
    public var delay: Int? { departureDelay ?? arrivalDelay }

    private enum CodingKeys: String, CodingKey {
        case stop, arrival, plannedArrival, departure, plannedDeparture, arrivalPlatform, departurePlatform, cancelled
        case arrivalDelay, departureDelay, loadFactor
    }

    public init(stop: Place, arrival: Date? = nil, departure: Date? = nil) {
        self.stop = stop
        self.arrival = arrival
        self.plannedArrival = arrival
        self.departure = departure
        self.plannedDeparture = departure
        self.cancelled = false
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stop = try c.decode(Place.self, forKey: .stop)
        arrival = try c.decodeIfPresent(Date.self, forKey: .arrival)
        plannedArrival = try c.decodeIfPresent(Date.self, forKey: .plannedArrival)
        departure = try c.decodeIfPresent(Date.self, forKey: .departure)
        plannedDeparture = try c.decodeIfPresent(Date.self, forKey: .plannedDeparture)
        arrivalPlatform = try c.decodeIfPresent(String.self, forKey: .arrivalPlatform)
        departurePlatform = try c.decodeIfPresent(String.self, forKey: .departurePlatform)
        cancelled = try c.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
        arrivalDelay = try? c.decodeIfPresent(Int.self, forKey: .arrivalDelay)
        departureDelay = try? c.decodeIfPresent(Int.self, forKey: .departureDelay)
        loadFactor = try? c.decodeIfPresent(String.self, forKey: .loadFactor)
    }
}

/// One part of a journey: a ride on one vehicle, or a walk. A trip returned by `/trips/:id` has the same shape.
public struct Leg: Decodable, Hashable, Identifiable, Sendable {
    public var origin: Place
    public var destination: Place
    public var departure: Date?
    public var plannedDeparture: Date?
    public var departureDelay: Int?
    public var arrival: Date?
    public var plannedArrival: Date?
    public var arrivalDelay: Int?
    public var departurePlatform: String?
    public var plannedDeparturePlatform: String?
    public var arrivalPlatform: String?
    public var plannedArrivalPlatform: String?
    public var line: Line?
    public var direction: String?
    public var walking: Bool
    /// Walking distance in metres.
    public var distance: Int?
    public var tripId: String?
    public var stopovers: [Stopover]?
    public var polyline: [Coordinate]?
    public var cancelled: Bool
    /// How often this line runs around this time, when the timetable says so.
    public var cycle: Cycle?
    /// Other runs of the same line from the same stop, e.g. the next one.
    public var alternatives: [Departure]?
    /// Notes on the ride: disruptions ("warning"), hints and status messages.
    public var remarks: [Remark]?
    /// How full the vehicle is expected to be, when the timetable says: "low-to-medium", "high",
    /// "very-high" or "exceptionally-high".
    public var loadFactor: String?
    /// A walk Flink put before or after what the timetable returned, because the address has no stop
    /// close by. The timetable doesn't know it.
    public var isAddedWalk = false

    public struct Cycle: Codable, Hashable, Sendable {
        /// Shortest and longest gap between runs, in seconds.
        public var min: Int?
        public var max: Int?
        public var nr: Int?

        public init(min: Int? = nil, max: Int? = nil, nr: Int? = nil) {
            self.min = min
            self.max = max
            self.nr = nr
        }
    }

    public var id: String {
        "\(tripId ?? origin.id)->\(destination.id)@\((plannedDeparture ?? departure)?.timeIntervalSince1970 ?? 0)"
    }
    public var isTransit: Bool { !walking && line != nil }

    private enum CodingKeys: String, CodingKey {
        case origin, destination, departure, plannedDeparture, departureDelay
        case arrival, plannedArrival, arrivalDelay
        case departurePlatform, plannedDeparturePlatform, arrivalPlatform, plannedArrivalPlatform
        case line, direction, walking, distance, tripId, id, stopovers, polyline, cancelled, cycle, alternatives, remarks
        case loadFactor
    }

    public init(
        origin: Place,
        destination: Place,
        departure: Date? = nil,
        arrival: Date? = nil,
        line: Line? = nil,
        direction: String? = nil,
        walking: Bool = false,
        stopovers: [Stopover]? = nil
    ) {
        self.origin = origin
        self.destination = destination
        self.departure = departure
        self.plannedDeparture = departure
        self.arrival = arrival
        self.plannedArrival = arrival
        self.line = line
        self.direction = direction
        self.walking = walking
        self.stopovers = stopovers
        self.cancelled = false
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        origin = try c.decode(Place.self, forKey: .origin)
        destination = try c.decode(Place.self, forKey: .destination)
        departure = try c.decodeIfPresent(Date.self, forKey: .departure)
        plannedDeparture = try c.decodeIfPresent(Date.self, forKey: .plannedDeparture)
        departureDelay = try c.decodeIfPresent(Int.self, forKey: .departureDelay)
        arrival = try c.decodeIfPresent(Date.self, forKey: .arrival)
        plannedArrival = try c.decodeIfPresent(Date.self, forKey: .plannedArrival)
        arrivalDelay = try c.decodeIfPresent(Int.self, forKey: .arrivalDelay)
        departurePlatform = try c.decodeIfPresent(String.self, forKey: .departurePlatform)
        plannedDeparturePlatform = try c.decodeIfPresent(String.self, forKey: .plannedDeparturePlatform)
        arrivalPlatform = try c.decodeIfPresent(String.self, forKey: .arrivalPlatform)
        plannedArrivalPlatform = try c.decodeIfPresent(String.self, forKey: .plannedArrivalPlatform)
        line = try c.decodeIfPresent(Line.self, forKey: .line)
        direction = try c.decodeIfPresent(String.self, forKey: .direction).map(ShortName.withoutCity)
        walking = try c.decodeIfPresent(Bool.self, forKey: .walking) ?? false
        distance = try c.decodeIfPresent(Int.self, forKey: .distance)
        if walking {
            distance = Self.believableWalk(distance, from: origin.coordinate, to: destination.coordinate,
                                           departs: plannedDeparture ?? departure, arrives: plannedArrival ?? arrival)
        }
        // Legs carry "tripId"; a trip from /trips/:id carries its own "id".
        tripId = try c.decodeIfPresent(String.self, forKey: .tripId) ?? c.decodeIfPresent(String.self, forKey: .id)
        stopovers = try c.decodeIfPresent([Stopover].self, forKey: .stopovers)
        polyline = (try? c.decodeIfPresent(GeoJSONFeatureCollection.self, forKey: .polyline))?.coordinates
        cancelled = try c.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
        cycle = try? c.decodeIfPresent(Cycle.self, forKey: .cycle)
        alternatives = try? c.decodeIfPresent([Departure].self, forKey: .alternatives)
        remarks = try? c.decodeIfPresent([Remark].self, forKey: .remarks)
        loadFactor = try? c.decodeIfPresent(String.self, forKey: .loadFactor)
    }

    /// Now and then the timetable gives a walk a distance it couldn't be walked in: 1 km in 4 minutes where
    /// the two stops are 200 m apart. Then the way between them is estimated instead, or left out when
    /// their positions aren't known, and the walk takes the timetable's time.
    static func believableWalk(_ metres: Int?, from: Coordinate?, to: Coordinate?, departs: Date?, arrives: Date?) -> Int? {
        guard let metres, let departs, let arrives else { return metres }
        let seconds = arrives.timeIntervalSince(departs)
        // Faster than anyone walks to a connection.
        guard seconds >= 60, Double(metres) / seconds > 2.5 else { return metres }
        guard let from, let to else { return nil }
        let estimate = from.distance(to: to) * 1.3
        // A long way round between two close points can be real: only a much longer one is replaced.
        return Double(metres) > estimate * 1.5 + 100 ? Int(estimate) : metres
    }
}

/// A note from the timetable: "warning" for disruptions, "hint" for things like bike carriage.
public struct Remark: Codable, Hashable, Sendable {
    public var type: String?
    public var code: String?
    public var summary: String?
    public var text: String?

    public init(type: String? = nil, code: String? = nil, summary: String? = nil, text: String? = nil) {
        self.type = type
        self.code = code
        self.summary = summary
        self.text = text
    }
}

public struct Journey: Decodable, Hashable, Identifiable, Sendable {
    public var legs: [Leg]
    public var refreshToken: String?
    /// Tickets for the journey, when asked for.
    public var tickets: [Ticket]?
    /// Set on a connection Flink put together itself, whose change is missed by the live times by a
    /// minute or two (see `TransferRisks`). Never set on what the timetable returned.
    public var transferRisk: TransferRisk?
    /// Where the trip pauses, when it has stops on the way (see `StopTrips`).
    public var stays: [Stay] = []

    private enum CodingKeys: String, CodingKey { case legs, refreshToken, tickets }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        legs = try c.decode([Leg].self, forKey: .legs)
        refreshToken = try c.decodeIfPresent(String.self, forKey: .refreshToken)
        tickets = try? c.decodeIfPresent([Ticket].self, forKey: .tickets)
    }

    public var id: String { refreshToken ?? legs.map(\.id).joined(separator: "|") }

    public var departure: Date? { legs.first?.departure ?? legs.first?.plannedDeparture }
    public var arrival: Date? { legs.last?.arrival ?? legs.last?.plannedArrival }
    public var transitLegs: [Leg] { legs.filter(\.isTransit) }
    /// Changes between rides; getting back on after a stay isn't one.
    public var transfers: Int {
        let cuts = [0] + stays.map { min($0.legIndex, legs.count) } + [legs.count]
        return zip(cuts, cuts.dropFirst()).reduce(0) { sum, part in
            sum + max(0, legs[part.0..<part.1].filter(\.isTransit).count - 1)
        }
    }
    public var duration: TimeInterval? {
        guard let departure, let arrival else { return nil }
        return arrival.timeIntervalSince(departure)
    }

    public init(legs: [Leg], refreshToken: String? = nil) {
        self.legs = legs
        self.refreshToken = refreshToken
    }
}

/// The walks between an address and the stop nearest to it that Flink adds to a journey when the
/// timetable finds no stop close by. Kept so they can be put back after the journey is looked up again.
public struct AddedWalks: Codable, Hashable, Sendable {
    public struct Walk: Codable, Hashable, Sendable {
        /// The address, and the stop walked to or from.
        public var address: Place
        public var stop: Place
        public var metres: Int
        public var seconds: TimeInterval
    }

    public var start: Walk?
    public var end: Walk?

    public init(start: Walk? = nil, end: Walk? = nil) {
        self.start = start
        self.end = end
    }
}

extension Journey {
    /// The journey as the timetable knows it.
    public var withoutAddedWalks: Journey {
        var journey = self
        journey.legs.removeAll(where: \.isAddedWalk)
        return journey
    }

    /// The walks Flink added, or nil when there are none.
    public var addedWalks: AddedWalks? {
        func walk(_ leg: Leg?, address: Place?, stop: Place?) -> AddedWalks.Walk? {
            guard let leg, leg.isAddedWalk, let address, let stop, let from = leg.departure, let to = leg.arrival else { return nil }
            return .init(address: address, stop: stop, metres: leg.distance ?? 0, seconds: to.timeIntervalSince(from))
        }
        let walks = AddedWalks(start: walk(legs.first, address: legs.first?.origin, stop: legs.first?.destination),
                               end: legs.count > 1 ? walk(legs.last, address: legs.last?.destination, stop: legs.last?.origin) : nil)
        return walks.start == nil && walks.end == nil ? nil : walks
    }

    /// The journey with a walk before its first and after its last leg, timed to fit it.
    public func adding(_ walks: AddedWalks?) -> Journey {
        guard let walks else { return self }
        var journey = self
        if let walk = walks.start, let departs = departure {
            var leg = Leg(origin: walk.address, destination: walk.stop, departure: departs.addingTimeInterval(-walk.seconds),
                          arrival: departs, walking: true)
            leg.distance = walk.metres
            leg.isAddedWalk = true
            // It moves with the ride, so it is planned and late like the ride.
            leg.departureDelay = legs.first?.departureDelay
            leg.arrivalDelay = legs.first?.departureDelay
            leg.plannedDeparture = legs.first?.plannedDeparture?.addingTimeInterval(-walk.seconds) ?? leg.departure
            leg.plannedArrival = legs.first?.plannedDeparture ?? leg.arrival
            journey.legs.insert(leg, at: 0)
        }
        if let walk = walks.end, let arrives = arrival {
            var leg = Leg(origin: walk.stop, destination: walk.address, departure: arrives,
                          arrival: arrives.addingTimeInterval(walk.seconds), walking: true)
            leg.distance = walk.metres
            leg.isAddedWalk = true
            leg.departureDelay = legs.last?.arrivalDelay
            leg.arrivalDelay = legs.last?.arrivalDelay
            leg.plannedDeparture = legs.last?.plannedArrival ?? leg.departure
            leg.plannedArrival = legs.last?.plannedArrival?.addingTimeInterval(walk.seconds) ?? leg.arrival
            journey.legs.append(leg)
        }
        return journey
    }
}

public struct JourneysResponse: Decodable, Sendable {
    public var journeys: [Journey]
    public var earlierRef: String?
    public var laterRef: String?
}

struct JourneyResponse: Decodable {
    var journey: Journey
}

struct TripResponse: Decodable {
    var trip: Leg
}

/// The polyline format of the API: a GeoJSON FeatureCollection of points.
struct GeoJSONFeatureCollection: Decodable {
    struct Feature: Decodable {
        struct Geometry: Decodable {
            var coordinates: [Double]
        }
        var geometry: Geometry
    }
    var features: [Feature]

    var coordinates: [Coordinate] {
        features.compactMap { feature in
            let c = feature.geometry.coordinates
            guard c.count >= 2 else { return nil }
            // GeoJSON order is [longitude, latitude].
            return Coordinate(latitude: c[1], longitude: c[0])
        }
    }
}

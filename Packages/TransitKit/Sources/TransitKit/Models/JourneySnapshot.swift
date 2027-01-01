import Foundation

/// Enough of a connection to find its rides again, kept with a followed trip: the timetable now and then
/// refuses its own token for a connection, and after a restart there is nothing else to go by.
public struct JourneySnapshot: Codable, Hashable, Sendable {
    struct Ride: Codable, Hashable, Sendable {
        var origin: Place
        var destination: Place
        var departure: Date?
        var plannedDeparture: Date?
        var arrival: Date?
        var plannedArrival: Date?
        var departurePlatform: String?
        var arrivalPlatform: String?
        var line: Line?
        var direction: String?
        var walking: Bool
        var distance: Int?
        var tripId: String?
        var stopovers: [Stopover]?
        /// The route on the map, thinned to what a phone screen can show.
        var polyline: [Coordinate]?
    }

    var rides: [Ride]
    var token: String?
    /// Where a trip with stops pauses. nil in snapshots kept before this was.
    var stays: [Stay]?

    public init(_ journey: Journey) {
        token = journey.refreshToken
        stays = journey.stays
        rides = journey.legs.map {
            Ride(origin: $0.origin, destination: $0.destination, departure: $0.departure, plannedDeparture: $0.plannedDeparture,
                 arrival: $0.arrival, plannedArrival: $0.plannedArrival, departurePlatform: $0.departurePlatform,
                 arrivalPlatform: $0.arrivalPlatform, line: $0.line, direction: $0.direction, walking: $0.walking,
                 distance: $0.distance, tripId: $0.tripId, stopovers: $0.stopovers,
                 polyline: $0.polyline.map { TakenLeg.sampled($0, max: 200) })
        }
    }

    /// The same without the routes on the map, small enough to send to the watch.
    public var compact: JourneySnapshot {
        var snapshot = self
        for index in snapshot.rides.indices { snapshot.rides[index].polyline = nil }
        return snapshot
    }

    /// The connection as last seen.
    public var journey: Journey {
        var journey = Journey(legs: rides.map { ride in
            var leg = Leg(origin: ride.origin, destination: ride.destination, departure: ride.departure,
                          arrival: ride.arrival, line: ride.line, direction: ride.direction, walking: ride.walking,
                          stopovers: ride.stopovers)
            leg.polyline = ride.polyline
            leg.plannedDeparture = ride.plannedDeparture
            leg.plannedArrival = ride.plannedArrival
            leg.departurePlatform = ride.departurePlatform
            leg.arrivalPlatform = ride.arrivalPlatform
            leg.distance = ride.distance
            leg.tripId = ride.tripId
            return leg
        }, refreshToken: token)
        journey.stays = stays ?? []
        return journey
    }
}

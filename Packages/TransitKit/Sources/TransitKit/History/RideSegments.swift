import Foundation

/// The part of a line the user rode, from where they got on to where they got off.
public struct RideSegment: Identifiable, Hashable, Sendable {
    public var line: String
    public var product: Product?
    public var coordinates: [Coordinate]
    /// How often this stretch was ridden.
    public var count: Int
    public var id: String
}

public enum RideSegments {
    /// A stop this far from the line is not taken to be on it.
    static let tolerance: Double = 500

    /// One segment for each stretch ridden, however often. Rides recorded with their route use it;
    /// older rides take the stretch of the line between the two stations, from the network data.
    public static func segments(for trips: [TakenTrip], map: NetworkMap?) -> [RideSegment] {
        var order: [String] = []
        var grouped: [String: RideSegment] = [:]
        for ride in trips.flatMap(\.rides) {
            guard let name = ride.lineName else { continue }
            let key = "\(LearnedRoutes.lineKey(name))|\(StationName.key(ride.origin))|\(StationName.key(ride.destination))"
            if grouped[key] != nil { grouped[key]?.count += 1; continue }
            guard let points = coordinates(of: ride, map: map) else { continue }
            grouped[key] = RideSegment(line: name, product: ride.product, coordinates: points, count: 1, id: key)
            order.append(key)
        }
        return order.compactMap { grouped[$0] }
    }

    static func coordinates(of ride: TakenLeg, map: NetworkMap?) -> [Coordinate]? {
        // A route recorded with the ride, if it still starts and ends at the stops. After the trip was
        // edited (another stop to get off at) the old route runs somewhere else and is ignored.
        if let route = ride.route, route.count > 1, endsAtStops(route, of: ride, map: map) { return route }
        guard let map, let name = ride.lineName,
              let line = map.lines.first(where: { LearnedRoutes.lineKey($0.name) == LearnedRoutes.lineKey(name) }),
              let from = station(ride.origin, on: line, in: map), let to = station(ride.destination, on: line, in: map)
        else { return nil }
        var best: (score: Double, points: [Coordinate])?
        for piece in line.paths where piece.count > 1 {
            let (i, di) = nearest(to: from, in: piece)
            let (j, dj) = nearest(to: to, in: piece)
            guard di <= tolerance, dj <= tolerance else { continue }
            let points = Array(piece[min(i, j)...max(i, j)])
            if best == nil || di + dj < best!.score { best = (di + dj, i <= j ? points : Array(points.reversed())) }
        }
        if let best, best.points.count > 1 { return best.points }
        return [from, to]
    }

    /// Whether the ends of a route lie near the stops the ride names. Stops the network data doesn't
    /// know (most bus stops) can't be checked, so the route is trusted then.
    static func endsAtStops(_ route: [Coordinate], of ride: TakenLeg, map: NetworkMap?) -> Bool {
        guard let map, let first = route.first, let last = route.last else { return true }
        func known(_ name: String) -> Coordinate? {
            let key = StationName.key(name)
            return map.stations.first { StationName.key($0.name) == key }?.coordinate
        }
        let reach = 800.0
        if let from = known(ride.origin), from.distance(to: first) > reach, from.distance(to: last) > reach { return false }
        if let to = known(ride.destination), to.distance(to: last) > reach, to.distance(to: first) > reach { return false }
        return true
    }

    private static func station(_ name: String, on line: NetworkMap.Line, in map: NetworkMap) -> Coordinate? {
        let key = StationName.key(name)
        return map.stations.first { $0.lines.contains(line.name) && StationName.key($0.name) == key }?.coordinate
    }

    private static func nearest(to point: Coordinate, in piece: [Coordinate]) -> (Int, Double) {
        var best = (0, Double.infinity)
        for (index, vertex) in piece.enumerated() {
            let d = vertex.distance(to: point)
            if d < best.1 { best = (index, d) }
        }
        return best
    }
}

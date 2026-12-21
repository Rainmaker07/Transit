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

    /// One segment for each stretch ridden, however often. Lines in the network data (S-Bahn, U-Bahn,
    /// trams) follow the track from there, so every ride of a line lies on the same drawing. Other
    /// rides (buses, ferries) use the route recorded with them; a ride on a line that was drawn
    /// before, between points that lie on that drawing, reuses it, and only a different route gets a
    /// line of its own.
    public static func segments(for trips: [TakenTrip], map: NetworkMap?) -> [RideSegment] {
        var order: [String] = []
        var grouped: [String: RideSegment] = [:]
        var recorded: [String: Bool] = [:]
        for ride in trips.flatMap(\.rides) {
            guard let name = ride.lineName else { continue }
            let key = "\(LearnedRoutes.lineKey(name))|\(StationName.key(ride.origin))|\(StationName.key(ride.destination))"
            if grouped[key] != nil { grouped[key]?.count += 1; continue }
            guard let (points, fromNetwork) = coordinates(of: ride, map: map) else { continue }
            grouped[key] = RideSegment(line: name, product: ride.product, coordinates: points, count: 1, id: key)
            recorded[key] = !fromNetwork
            order.append(key)
        }
        // Longer drawings first, so shorter stretches of a line are cut out of them.
        var drawn: [String: [[Coordinate]]] = [:]
        let longestFirst = order.sorted { length(grouped[$0]!.coordinates) > length(grouped[$1]!.coordinates) }
        for key in longestFirst {
            guard var segment = grouped[key] else { continue }
            let line = LearnedRoutes.lineKey(segment.line)
            if recorded[key] == true {
                for known in drawn[line] ?? [] {
                    if let clipped = RouteClip.clip(segment.coordinates, to: known) { segment.coordinates = clipped; break }
                }
                grouped[key] = segment
            }
            drawn[line, default: []].append(segment.coordinates)
        }
        return order.compactMap { grouped[$0] }
    }

    private static func length(_ points: [Coordinate]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// The points of a ride and whether they come from the network data.
    static func coordinates(of ride: TakenLeg, map: NetworkMap?) -> ([Coordinate], Bool)? {
        if let points = networkStretch(of: ride, map: map) { return (points, true) }
        // A route recorded with the ride, if it still starts and ends at the stops. After the trip was
        // edited (another stop to get off at) the old route runs somewhere else and is ignored.
        if let route = ride.route, route.count > 1, endsAtStops(route, of: ride, map: map) { return (route, false) }
        guard let map, let name = ride.lineName,
              let line = map.lines.first(where: { LearnedRoutes.lineKey($0.name) == LearnedRoutes.lineKey(name) }),
              let from = station(ride.origin, on: line, in: map), let to = station(ride.destination, on: line, in: map)
        else { return nil }
        return ([from, to], false)
    }

    /// The stretch of a network line between the two stations, along its track.
    static func networkStretch(of ride: TakenLeg, map: NetworkMap?) -> [Coordinate]? {
        guard let map, let name = ride.lineName,
              let line = map.lines.first(where: { LearnedRoutes.lineKey($0.name) == LearnedRoutes.lineKey(name) }),
              let from = station(ride.origin, on: line, in: map), let to = station(ride.destination, on: line, in: map)
        else { return nil }
        var best: (score: Double, points: [Coordinate])?
        for piece in line.paths where piece.count > 1 {
            // Some drawings run out along one track and back along the other, so a station has a
            // vertex on each way. Take the pair of vertices with the shortest stretch between them,
            // not just the nearest ones, or the ride is drawn out to the end of the line and back.
            let starts = candidates(near: from, in: piece), ends = candidates(near: to, in: piece)
            guard !starts.isEmpty, !ends.isEmpty else { continue }
            var walked = [0.0]
            for index in 1..<piece.count { walked.append(walked[index - 1] + piece[index - 1].distance(to: piece[index])) }
            var pair: (length: Double, i: Int, j: Int, off: Double)?
            for a in starts { for b in ends {
                let length = abs(walked[a.index] - walked[b.index])
                if pair == nil || length + a.distance + b.distance < pair!.length + pair!.off { pair = (length, a.index, b.index, a.distance + b.distance) }
            } }
            guard let pair else { continue }
            let points = Array(piece[min(pair.i, pair.j)...max(pair.i, pair.j)])
            let score = pair.off
            if best == nil || pair.length + score < best!.score { best = (pair.length + score, pair.i <= pair.j ? points : Array(points.reversed())) }
        }
        if let best, best.points.count > 1 { return best.points }
        return nil
    }

    /// The stations of the ride's network line between its two stops, in riding order. For rides with no
    /// recorded stops: entered by hand, from before 0.8, or edited to another line.
    static func stationsAlong(_ ride: TakenLeg, map: NetworkMap?) -> [String] {
        guard let map, let name = ride.lineName,
              let line = map.lines.first(where: { LearnedRoutes.lineKey($0.name) == LearnedRoutes.lineKey(name) }),
              let stretch = networkStretch(of: ride, map: map), stretch.count > 1 else { return [] }
        let ends: Set<String> = [StationName.key(ride.origin), StationName.key(ride.destination)]
        var found: [(along: Double, name: String)] = []
        var seen = Set<String>()
        for station in map.stations where station.lines.contains(line.name) {
            let key = StationName.key(station.name)
            guard !ends.contains(key), !seen.contains(key),
                  let along = progress(of: station.coordinate, along: stretch, within: 150) else { continue }
            seen.insert(key)
            found.append((along, station.name))
        }
        return found.sorted { $0.along < $1.along }.map(\.name)
    }

    /// How far along `path` (in metres from its start) the point lies, when it is within `limit` metres of it.
    private static func progress(of point: Coordinate, along path: [Coordinate], within limit: Double) -> Double? {
        func xy(_ c: Coordinate) -> (Double, Double) {
            ((c.longitude - point.longitude) * 111_320 * cos(point.latitude * .pi / 180), (c.latitude - point.latitude) * 110_540)
        }
        var best: (distance: Double, along: Double)?
        var walked = 0.0
        for index in 1..<path.count {
            let (ax, ay) = xy(path[index - 1]), (bx, by) = xy(path[index])
            let dx = bx - ax, dy = by - ay
            let length = (dx * dx + dy * dy).squareRoot()
            let t = length == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / (length * length)))
            let distance = ((ax + t * dx) * (ax + t * dx) + (ay + t * dy) * (ay + t * dy)).squareRoot()
            if best == nil || distance < best!.distance { best = (distance, walked + t * length) }
            walked += length
        }
        guard let best, best.distance <= limit else { return nil }
        return best.along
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

    /// The vertices of a piece within the tolerance of a point.
    private static func candidates(near point: Coordinate, in piece: [Coordinate]) -> [(index: Int, distance: Double)] {
        piece.enumerated().compactMap { index, vertex in
            let d = vertex.distance(to: point)
            return d <= tolerance ? (index, d) : nil
        }
    }
}

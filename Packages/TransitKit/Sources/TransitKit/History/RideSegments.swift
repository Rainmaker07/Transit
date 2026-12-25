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
    public static func segments(for trips: [TakenTrip], map: NetworkMap?, buses: BusNetwork? = nil) -> [RideSegment] {
        var order: [String] = []
        var grouped: [String: RideSegment] = [:]
        var recorded: [String: Bool] = [:]
        for ride in trips.flatMap(\.rides) {
            guard let name = ride.lineName else { continue }
            let key = "\(LearnedRoutes.lineKey(name))|\(StationName.key(ride.origin))|\(StationName.key(ride.destination))"
            if grouped[key] != nil { grouped[key]?.count += 1; continue }
            guard let (points, fromNetwork) = coordinates(of: ride, map: map, buses: buses) else { continue }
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
    static func coordinates(of ride: TakenLeg, map: NetworkMap?, buses: BusNetwork? = nil) -> ([Coordinate], Bool)? {
        if let points = networkStretch(of: ride, map: map) { return (points, true) }
        // A bus or ferry whose stops are known: the recorded route may still run to a stop the ride was
        // changed from. Then only the part between the two stops counts, or else the way from stop to stop.
        let stops = buses?.stretch(on: (ride.lineName ?? "").replacingOccurrences(of: " ", with: ""),
                                   from: ride.origin, to: ride.destination) ?? []
        if let from = stops.first, let to = stops.last {
            guard let route = ride.route, route.count > 1, let first = route.first, let last = route.last else { return (stops, false) }
            let fits = from.distance(to: first) <= RouteClip.tolerance && to.distance(to: last) <= RouteClip.tolerance
            return (fits ? route : RouteClip.clip([from, to], to: route) ?? stops, false)
        }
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
            // Some drawings run out along one track and back along the other, so a station is passed
            // twice. Take the two passes with the shortest stretch between them, not just the nearest
            // ones, or the ride is drawn out to the end of the line and back. Being off the station
            // counts three times, so a stretch isn't cut short to save a few metres.
            let starts = passes(of: from, along: piece), ends = passes(of: to, along: piece)
            guard !starts.isEmpty, !ends.isEmpty else { continue }
            let total = length(piece)
            // A ring line, or a drawing that comes back to where it began, can be ridden across its seam.
            let closed = total > 2000 && piece[0].distance(to: piece[piece.count - 1]) < 300
            for a in starts {
                for b in ends {
                    let direct = abs(a.along - b.along)
                    let across = closed && total - direct < direct
                    let score = (across ? total - direct : direct) + 3 * (a.distance + b.distance)
                    if best == nil || score < best!.score { best = (score, cut(piece, from: a, to: b, across: across)) }
                }
            }
        }
        if let best, best.points.count > 1 { return best.points }
        return nil
    }

    /// Where a line drawing passes a point.
    struct Pass {
        /// Metres from the start of the drawing.
        var along: Double
        /// Metres from the point.
        var distance: Double
        /// The pass lies between this vertex and the next.
        var segment: Int
        var point: Coordinate
    }

    /// Each time the drawing comes closest to the point, within the tolerance.
    static func passes(of point: Coordinate, along path: [Coordinate]) -> [Pass] {
        let east = 111_320 * cos(point.latitude * .pi / 180), north = 110_540.0
        var all: [Pass] = []
        all.reserveCapacity(path.count)
        var walked = 0.0
        for index in 1..<path.count {
            let ax = (path[index - 1].longitude - point.longitude) * east, ay = (path[index - 1].latitude - point.latitude) * north
            let dx = (path[index].longitude - point.longitude) * east - ax, dy = (path[index].latitude - point.latitude) * north - ay
            let squared = dx * dx + dy * dy
            let t = squared == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / squared))
            let x = ax + t * dx, y = ay + t * dy
            all.append(Pass(along: walked + t * squared.squareRoot(), distance: (x * x + y * y).squareRoot(), segment: index - 1,
                            point: Coordinate(latitude: point.latitude + y / north, longitude: point.longitude + x / east)))
            walked += squared.squareRoot()
        }
        return all.indices.filter { i in
            all[i].distance <= tolerance && (i == 0 || all[i - 1].distance > all[i].distance)
                && (i + 1 == all.count || all[i + 1].distance >= all[i].distance)
        }.map { all[$0] }
    }

    /// The drawing between two passes, in that order; `across` goes over its end and start.
    private static func cut(_ path: [Coordinate], from a: Pass, to b: Pass, across: Bool) -> [Coordinate] {
        let forward = a.along <= b.along
        let first = forward ? a : b, last = forward ? b : a
        var points: [Coordinate] = []
        if across {
            points.append(last.point)
            points.append(contentsOf: path[(last.segment + 1)...])
            points.append(contentsOf: path[...first.segment])
            points.append(first.point)
        } else {
            points.append(first.point)
            if first.segment < last.segment { points.append(contentsOf: path[(first.segment + 1)...last.segment]) }
            points.append(last.point)
        }
        // `points` runs forwards along the drawing: from a to b, except when that is the other way round.
        if forward == across { points.reverse() }
        var result: [Coordinate] = []
        for point in points where result.last != point { result.append(point) }
        return result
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
        passes(of: point, along: path).min { $0.distance < $1.distance }.flatMap { $0.distance <= limit ? $0.along : nil }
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
}

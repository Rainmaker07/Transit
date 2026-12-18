import Foundation

/// Cuts a stretch out of a line that was drawn before, so a shorter ride on the same route lies exactly
/// on it instead of beside it.
enum RouteClip {
    /// How far a ride's ends may lie from the drawn line.
    static let tolerance: Double = 150

    struct Projection {
        var position: Double   // segment index plus the fraction along it
        var distance: Double   // metres from the line
        var point: Coordinate
    }

    /// The ride, cut out of `known`, when both its ends lie on it and the stretch between them is about
    /// as long as the ride; nil when the ride follows another route.
    static func clip(_ ride: [Coordinate], to known: [Coordinate]) -> [Coordinate]? {
        guard known.count > 1, let first = ride.first, let last = ride.last,
              let a = project(first, onto: known), let b = project(last, onto: known),
              a.distance <= tolerance, b.distance <= tolerance, a.position != b.position else { return nil }
        let (low, high) = a.position <= b.position ? (a, b) : (b, a)
        var points = [low.point]
        let from = Int(low.position.rounded(.down)) + 1
        let to = Int(high.position.rounded(.down))
        if to >= from { points += known[from...to] }
        points.append(high.point)
        // A ride that loops, or takes another way round, would be cut out as a much longer stretch.
        let direct = first.distance(to: last)
        let along = zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        guard along <= direct * 2.5 + 300 else { return nil }
        return a.position <= b.position ? points : points.reversed()
    }

    static func project(_ p: Coordinate, onto line: [Coordinate]) -> Projection? {
        let latScale = 110_540.0
        let lonScale = 111_320.0 * cos(p.latitude * .pi / 180)
        func xy(_ c: Coordinate) -> (Double, Double) { ((c.longitude - p.longitude) * lonScale, (c.latitude - p.latitude) * latScale) }
        var best: Projection?
        for index in 0..<(line.count - 1) {
            let (ax, ay) = xy(line[index]), (bx, by) = xy(line[index + 1])
            let dx = bx - ax, dy = by - ay
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / lengthSquared))
            let px = ax + t * dx, py = ay + t * dy
            let distance = (px * px + py * py).squareRoot()
            if best == nil || distance < best!.distance {
                let point = Coordinate(latitude: line[index].latitude + (line[index + 1].latitude - line[index].latitude) * t,
                                       longitude: line[index].longitude + (line[index + 1].longitude - line[index].longitude) * t)
                best = Projection(position: Double(index) + t, distance: distance, point: point)
            }
        }
        return best
    }
}

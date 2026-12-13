import Foundation

/// Which side of the road a bus or tram stop is on, from where the user arrives: "Across the road ·
/// the bus drives off to your left." Buses stop at the kerb on their right (right-hand traffic).
public struct RoadSide: Hashable, Sendable {
    public enum DriveOff: Sendable { case left, right, ahead, behind }

    public var acrossRoad: Bool
    public var driveOff: DriveOff

    /// "Across the road" or "On your side of the road".
    public var headline: String { acrossRoad ? "Across the road" : "On your side of the road" }

    /// "The bus drives off to your left."
    public var detail: String {
        switch driveOff {
        case .left: return "The bus drives off to your left."
        case .right: return "The bus drives off to your right."
        case .ahead: return "The bus drives off the way you are walking."
        case .behind: return "The bus drives off back the way you came."
        }
    }

    /// `stop`: the stopping point, `next`: the next stop of the ride (gives the driving direction),
    /// `approach`: where the user comes from, a few metres before the stop. Nil when it can't be
    /// told, e.g. the user is already at the stop.
    public static func describe(stop: Coordinate, next: Coordinate, approach: Coordinate) -> RoadSide? {
        let heading = vector(from: stop, to: next)
        let fromStop = vector(from: stop, to: approach)
        guard length(heading) > 20, length(fromStop) > 5 else { return nil }
        // Which side of the bus's line of travel the user is on: negative is its right-hand side.
        let lateral = (heading.x * fromStop.y - heading.y * fromStop.x) / length(heading)
        // Anyone within a few metres of the line is at the kerb.
        let across = lateral > 5
        // The user's walking direction, towards the stop.
        let facing = (x: -fromStop.x, y: -fromStop.y)
        let side = (facing.x * heading.y - facing.y * heading.x) / (length(facing) * length(heading))
        let along = (facing.x * heading.x + facing.y * heading.y) / (length(facing) * length(heading))
        let drive: DriveOff
        if abs(side) < 0.35 { drive = along > 0 ? .ahead : .behind }
        else { drive = side > 0 ? .left : .right }
        return RoadSide(acrossRoad: across, driveOff: drive)
    }

    /// The side of the road for getting on `leg`, arriving from `approach`.
    public static func boarding(leg: Leg, stop: Coordinate?, approach: Coordinate?) -> RoadSide? {
        guard leg.isTransit, let product = leg.line?.product, product == .bus || product == .tram,
              let stop = stop ?? leg.origin.coordinate, let approach,
              let next = leg.stopovers?.dropFirst().compactMap({ $0.stop.coordinate }).first else { return nil }
        return describe(stop: stop, next: next, approach: approach)
    }

    /// Where the user comes from just before leg `index`: about 25 m back along the walk that
    /// leads to it, or the end of the previous ride (or `change` start).
    public static func approach(before index: Int, in journey: Journey, change: Coordinate? = nil) -> Coordinate? {
        guard index > 0 else { return nil }
        let previous = journey.legs[index - 1]
        if previous.walking {
            if let path = previous.polyline, path.count > 1 {
                var travelled = 0.0
                var last = path[path.count - 1]
                for point in path.dropLast().reversed() {
                    travelled += last.distance(to: point)
                    last = point
                    if travelled >= 25 { return point }
                }
                return path[0]
            }
            return previous.origin.coordinate
        }
        return change ?? previous.destination.coordinate
    }

    private static func vector(from a: Coordinate, to b: Coordinate) -> (x: Double, y: Double) {
        ((b.longitude - a.longitude) * cos(a.latitude * .pi / 180) * 111_320, (b.latitude - a.latitude) * 110_540)
    }

    private static func length(_ v: (x: Double, y: Double)) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }
}

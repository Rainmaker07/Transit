import Foundation

/// One stopping point of a bus or tram stop with several: where it is, its sign, and which lines
/// call there towards which next stop.
public struct StopPosition: Decodable, Hashable, Identifiable, Sendable {
    public var name: String
    public var coordinate: Coordinate
    /// The letter or number signed at the stopping point, e.g. "B".
    public var label: String?
    /// Lines calling here, with the next stops they go on to.
    public var lines: [String: [String]]
    /// Which of the lines are trams; the rest are buses.
    public var tramLines: Set<String>
    public var id: String { "\(name)@\(coordinate.latitude),\(coordinate.longitude)" }

    private enum CodingKeys: String, CodingKey { case n, lat, lon, ref, l, t }

    public init(name: String, coordinate: Coordinate, label: String? = nil, lines: [String: [String]],
                tramLines: Set<String> = []) {
        self.name = name
        self.coordinate = coordinate
        self.label = label
        self.lines = lines
        self.tramLines = tramLines
    }

    public func product(of line: String) -> Product { tramLines.contains(line) ? .tram : .bus }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .n)
        coordinate = Coordinate(latitude: try c.decode(Double.self, forKey: .lat), longitude: try c.decode(Double.self, forKey: .lon))
        label = try c.decodeIfPresent(String.self, forKey: .ref)
        lines = try c.decodeIfPresent([String: [String]].self, forKey: .l) ?? [:]
        tramLines = Set(try c.decodeIfPresent([String].self, forKey: .t) ?? [])
    }

    public func serves(_ line: String) -> Bool {
        lines.keys.contains { PlatformExitInfo.normalizeLine($0) == PlatformExitInfo.normalizeLine(line) }
    }

    func nextStops(of line: String) -> [String] {
        lines.first { PlatformExitInfo.normalizeLine($0.key) == PlatformExitInfo.normalizeLine(line) }?.value ?? []
    }

    /// "Stop B" or "the stop".
    public var title: String { label.map { "Stop \($0)" } ?? "the stop" }
}

/// Where a bus or tram ride starts or ends at a stop with several stopping points.
public struct StopPointAdvice: Hashable, Sendable {
    public var position: StopPosition
    /// The street in the timetable's stop name, e.g. "Schloßstr." from "Rathaus Steglitz [Schloßstr.]".
    public var street: String?
    /// The other stopping points of the same stop, so the user knows there is a choice.
    public var others: Int

    /// "Stop B · Schloßstr."
    public var summary: String {
        [position.label.map { "Stop \($0)" }, street].compactMap { $0 }.joined(separator: " · ")
    }
}

public struct StopPositionIndex: Sendable {
    public var positions: [StopPosition]
    private var byName: [String: [StopPosition]]

    public init(positions: [StopPosition]) {
        self.positions = positions
        byName = Dictionary(grouping: positions) { NameMatch.normalize($0.name) }
    }

    private struct Document: Decodable { var positions: [StopPosition] }

    public static func load(from data: Data) throws -> StopPositionIndex {
        StopPositionIndex(positions: try JSONDecoder().decode(Document.self, from: data).positions)
    }

    /// The stopping points of a stop: same name, near it.
    public func points(at place: Place, within radius: Double = 500) -> [StopPosition] {
        let found = byName[NameMatch.normalize(place.name)] ?? []
        guard let coordinate = place.coordinate else { return found }
        return found.filter { $0.coordinate.distance(to: coordinate) <= radius }
    }

    /// Where to get on a ride: the point its line leaves from towards the ride's next stop.
    public func boarding(for leg: Leg) -> StopPointAdvice? {
        guard leg.isTransit, let line = leg.line?.name, let product = leg.line?.product,
              product == .bus || product == .tram else { return nil }
        let all = points(at: leg.origin)
        let candidates = all.filter { $0.serves(line) }
        guard !candidates.isEmpty else { return nil }
        var pick: StopPosition?
        if candidates.count == 1 {
            pick = candidates[0]
        } else if let next = leg.stopovers?.dropFirst().first?.stop.name {
            let wanted = NameMatch.normalize(next)
            pick = candidates.first { $0.nextStops(of: line).contains { NameMatch.normalize($0) == wanted } }
        }
        guard let pick else { return nil }
        return StopPointAdvice(position: pick, street: Self.street(in: leg.origin.name), others: max(0, all.count - 1))
    }

    /// Where a ride ends: the point its line stops at coming from the ride's previous stop.
    public func alighting(for leg: Leg) -> StopPointAdvice? {
        guard leg.isTransit, let line = leg.line?.name, let product = leg.line?.product,
              product == .bus || product == .tram else { return nil }
        let all = points(at: leg.destination)
        var candidates = all.filter { $0.serves(line) }
        if candidates.count > 1, let stopovers = leg.stopovers, stopovers.count >= 2 {
            // The point for the other direction goes on to the stop the ride came from.
            let previous = NameMatch.normalize(stopovers[stopovers.count - 2].stop.name)
            candidates = candidates.filter { !$0.nextStops(of: line).contains { NameMatch.normalize($0) == previous } }
        }
        guard candidates.count == 1 else { return nil }
        return StopPointAdvice(position: candidates[0], street: Self.street(in: leg.destination.name), others: max(0, all.count - 1))
    }

    /// The text in square brackets of a stop name.
    public static func street(in name: String) -> String? {
        guard let open = name.firstIndex(of: "["), let close = name[open...].firstIndex(of: "]") else { return nil }
        let inner = name[name.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        return inner.isEmpty ? nil : inner
    }
}

/// Getting from one ride to a bus or tram that leaves from a different spot.
public struct StopChange: Hashable, Sendable {
    /// Where the user starts: the stop point or exit they arrive at.
    public var from: Coordinate
    public var to: StopPointAdvice
    public var line: String
    public var metres: Double
    /// "north-east".
    public var direction: String

    /// Changes onto a bus or tram whose stopping point is more than `minimum` metres from where the
    /// previous ride ends, keyed by the leg index of the bus or tram.
    public static func changes(in journey: Journey, index: StopPositionIndex,
                               exits: [Int: LegBoardingAdvice] = [:], minimum: Double = 25) -> [Int: StopChange] {
        var result: [Int: StopChange] = [:]
        var lastRide: Int?
        for (i, leg) in journey.legs.enumerated() where leg.isTransit {
            defer { lastRide = i }
            guard let previous = lastRide, let target = index.boarding(for: leg), let line = leg.line?.name else { continue }
            let before = journey.legs[previous]
            let start = index.alighting(for: before)?.position.coordinate
                ?? exits[previous]?.recommended?.exit.coordinate
                ?? before.destination.coordinate
            guard let start else { continue }
            let metres = start.distance(to: target.position.coordinate)
            guard metres >= minimum else { continue }
            result[i] = StopChange(from: start, to: target, line: line, metres: metres,
                                   direction: compass(from: start, to: target.position.coordinate))
        }
        return result
    }

    static func compass(from a: Coordinate, to b: Coordinate) -> String {
        let dx = (b.longitude - a.longitude) * cos(a.latitude * .pi / 180)
        let dy = b.latitude - a.latitude
        let angle = (atan2(dx, dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        let names = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
        return names[Int((angle + 22.5) / 45) % 8]
    }
}

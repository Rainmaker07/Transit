import Foundation

/// Where the escalators of stations are, from OpenStreetMap. Positions only: whether one is
/// running is not known from this data.
public struct EscalatorIndex: Decodable, Sendable {
    public struct Escalator: Decodable, Hashable, Sendable {
        public var lat: Double
        public var lon: Double
        /// "forward", "backward" or "reversible" when tagged.
        public var dir: String?
        public var level: String?
        public var coordinate: Coordinate { Coordinate(latitude: lat, longitude: lon) }
    }

    public var stations: [String: [Escalator]]
    public var attribution: String?
    private var byKey: [String: [Escalator]] = [:]

    private enum CodingKeys: String, CodingKey { case stations, attribution }

    public init(stations: [String: [Escalator]]) {
        self.stations = stations
        byKey = Self.index(stations)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stations = try c.decodeIfPresent([String: [Escalator]].self, forKey: .stations) ?? [:]
        attribution = try c.decodeIfPresent(String.self, forKey: .attribution)
        byKey = Self.index(stations)
    }

    private static func index(_ stations: [String: [Escalator]]) -> [String: [Escalator]] {
        var result: [String: [Escalator]] = [:]
        for (name, list) in stations { result[StationName.key(name), default: []] += list }
        return result
    }

    public static func load(from data: Data) -> EscalatorIndex? {
        try? JSONDecoder().decode(EscalatorIndex.self, from: data)
    }

    /// The escalators of a station by any of its names ("S+U Alexanderplatz Bhf (Berlin)").
    public func escalators(at stationName: String) -> [Escalator] {
        byKey[StationName.key(stationName.replacingOccurrences(of: " Bhf", with: ""))] ?? []
    }
}

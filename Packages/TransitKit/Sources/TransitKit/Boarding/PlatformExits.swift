import Foundation

public enum ExitKind: String, Codable, CaseIterable, Hashable, Sendable {
    case stairs, escalator, elevator, ramp

    public var displayName: String {
        switch self {
        case .stairs: return "Stairs"
        case .escalator: return "Escalator"
        case .elevator: return "Elevator"
        case .ramp: return "Ramp"
        }
    }
}

/// The side of the train the doors open on, seen in the direction of travel.
public enum DoorSide: String, Codable, Hashable, Sendable {
    case left, right

    public var instruction: String { "Doors open on the \(rawValue)" }
}

/// Which way an escalator runs, for someone who has just got off the train.
public enum EscalatorRun: String, Codable, Hashable, Sendable {
    /// It takes you off the platform.
    case leaving
    /// It only brings people to the platform.
    case arriving
}

public enum VerticalDirection: String, Codable, Hashable, Sendable {
    case up, down
    public var opposite: VerticalDirection { self == .up ? .down : .up }
}

/// One way off a platform: stairs, escalator or elevator to the street or to another line.
public struct PlatformExit: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Where the exit leaves the platform, from 0 to 1. 0 is the end of the platform farthest from
    /// `PlatformExitInfo.towardsStopName`, 1 is the end nearest to it.
    public var position: Double
    public var kind: ExitKind
    /// Streets, squares or landmarks this exit leads to.
    public var leadsTo: [String]
    /// Lines reached most directly through this exit, e.g. ["U2", "S5"].
    public var transfers: [String]
    /// Where the exit meets the platform, when known.
    public var coordinate: Coordinate?
    /// Where the data came from, e.g. "OpenStreetMap".
    public var source: String?
    /// Which way the escalator runs, also when it stands next to stairs. Nil when that isn't known.
    public var escalator: EscalatorRun?
    /// Whether one leaves the platform upwards or downwards here, when known.
    public var leavesBy: VerticalDirection?

    /// False for an escalator that only brings people to the platform.
    public var isWayOff: Bool { kind != .escalator || escalator != .arriving }

    /// The way the escalator itself moves, when known.
    public var escalatorDirection: VerticalDirection? {
        switch escalator {
        case .leaving: return leavesBy
        case .arriving: return leavesBy?.opposite
        case nil: return nil
        }
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        position: Double,
        kind: ExitKind = .stairs,
        leadsTo: [String] = [],
        transfers: [String] = [],
        coordinate: Coordinate? = nil,
        source: String? = nil,
        escalator: EscalatorRun? = nil,
        leavesBy: VerticalDirection? = nil
    ) {
        self.id = id
        self.name = name
        self.escalator = escalator
        self.leavesBy = leavesBy
        self.position = min(max(position, 0), 1)
        self.kind = kind
        self.leadsTo = leadsTo
        self.transfers = transfers
        self.coordinate = coordinate
        self.source = source
    }

    private enum CodingKeys: String, CodingKey { case id, name, position, kind, leadsTo, transfers, coordinate, source, escalator, leavesBy }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decode(String.self, forKey: .name)
        position = min(max(try c.decode(Double.self, forKey: .position), 0), 1)
        kind = try c.decodeIfPresent(ExitKind.self, forKey: .kind) ?? .stairs
        leadsTo = try c.decodeIfPresent([String].self, forKey: .leadsTo) ?? []
        transfers = try c.decodeIfPresent([String].self, forKey: .transfers) ?? []
        coordinate = try c.decodeIfPresent(Coordinate.self, forKey: .coordinate)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        // A word a later version may add must not cost the whole exit.
        escalator = try? c.decodeIfPresent(EscalatorRun.self, forKey: .escalator)
        leavesBy = try? c.decodeIfPresent(VerticalDirection.self, forKey: .leavesBy)
    }
}

/// The exits of one platform, for the lines that stop there.
public struct PlatformExitInfo: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var stationId: String
    public var stationName: String
    /// Lines stopping at this platform, e.g. ["U8"].
    public var lines: [String]
    /// The neighbouring station that position 1 of the platform faces.
    public var towardsStopId: String?
    public var towardsStopName: String
    public var exits: [PlatformExit]
    /// False for data that has not been checked on site.
    public var verified: Bool
    public var notes: String?
    /// True for entries the user recorded on this device.
    public var userContributed: Bool
    /// The platform's two ends: position 0 first, position 1 second. With these, the direction a
    /// train runs along the platform is worked out from where it comes from.
    public var ends: [Coordinate]?
    /// The middle of the platform, used to match it to a stop by distance.
    public var center: Coordinate?
    /// Platform numbers as signed at the station, e.g. ["1", "2"].
    public var platformRefs: [String]
    /// Where the data came from, e.g. "OpenStreetMap".
    public var source: String?
    /// The side the doors open, "left" or "right", for trains running towards position 1
    /// ("towards") and the other way ("away").
    public var doorSide: [String: String]?

    /// Which side the doors open for a train running towards position 1 or away from it.
    public func doorSide(travellingTowards: Bool) -> DoorSide? {
        doorSide?[travellingTowards ? "towards" : "away"].flatMap(DoorSide.init(rawValue:))
    }

    public init(
        id: String = UUID().uuidString,
        stationId: String,
        stationName: String,
        lines: [String],
        towardsStopId: String?,
        towardsStopName: String,
        exits: [PlatformExit],
        verified: Bool = false,
        notes: String? = nil,
        userContributed: Bool = false,
        ends: [Coordinate]? = nil,
        center: Coordinate? = nil,
        platformRefs: [String] = [],
        source: String? = nil,
        doorSide: [String: String]? = nil
    ) {
        self.id = id
        self.stationId = stationId
        self.stationName = stationName
        self.lines = lines
        self.towardsStopId = towardsStopId
        self.towardsStopName = towardsStopName
        self.exits = exits
        self.verified = verified
        self.notes = notes
        self.userContributed = userContributed
        self.ends = ends
        self.center = center
        self.platformRefs = platformRefs
        self.source = source
        self.doorSide = doorSide
    }

    private enum CodingKeys: String, CodingKey {
        case id, stationId, stationName, lines, towardsStopId, towardsStopName, exits, verified, notes, userContributed
        case ends, center, platformRefs, source, doorSide
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stationId = try c.decode(String.self, forKey: .stationId)
        lines = try c.decode([String].self, forKey: .lines)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "\(stationId)-\(lines.joined(separator: "+"))"
        stationName = try c.decode(String.self, forKey: .stationName)
        towardsStopId = try c.decodeIfPresent(String.self, forKey: .towardsStopId)
        towardsStopName = try c.decodeIfPresent(String.self, forKey: .towardsStopName) ?? ""
        exits = try c.decode([PlatformExit].self, forKey: .exits)
        verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        userContributed = try c.decodeIfPresent(Bool.self, forKey: .userContributed) ?? false
        let ends = try c.decodeIfPresent([Coordinate].self, forKey: .ends)
        self.ends = ends?.count == 2 ? ends : nil
        center = try c.decodeIfPresent(Coordinate.self, forKey: .center)
        platformRefs = try c.decodeIfPresent([String].self, forKey: .platformRefs) ?? []
        source = try c.decodeIfPresent(String.self, forKey: .source)
        doorSide = try? c.decodeIfPresent([String: String].self, forKey: .doorSide)
    }

    /// "Towards X" for the direction of position 1, or a neutral label when no neighbour is known.
    public var towardsLabel: String {
        towardsStopName.isEmpty ? "the far end" : towardsStopName
    }

    /// Whether the platform is signed with `number`, e.g. "2" for "Pl. 2". True when either is unknown.
    public func hasPlatformNumber(_ number: String?) -> Bool {
        guard let number, !platformRefs.isEmpty else { return true }
        let wanted = number.trimmingCharacters(in: .whitespaces).lowercased()
        return platformRefs.contains { $0.lowercased() == wanted }
    }

    public func serves(line: String) -> Bool {
        serves(normalizedLine: Self.normalizeLine(line))
    }

    /// As above for a line name that is already normalised, for asking many platforms about one line.
    func serves(normalizedLine wanted: String) -> Bool {
        lines.contains { $0 == wanted || Self.normalizeLine($0) == wanted }
    }

    static func normalizeLine(_ name: String) -> String {
        // Most names are in this form already ("U8", "RE1"), which is much quicker to see than to make.
        if name.utf8.allSatisfy({ ($0 >= 65 && $0 <= 90) || ($0 >= 48 && $0 <= 57) }) { return name }
        return name.replacingOccurrences(of: " ", with: "").uppercased()
    }
}

/// All known platform exit layouts.
public struct ExitDatabase: Sendable {
    public var platforms: [PlatformExitInfo]
    /// Credit line for the data sources, e.g. "© OpenStreetMap contributors".
    public var attribution: String?
    public var generatedAt: Date?
    /// Exits the user picked after a trip, keyed by `LegBoardingAdvice.preferenceKey`. They win over
    /// the computed recommendation.
    public var preferences: [String: String] = [:]

    /// How far a stop's position may be from a platform's middle for the two to match.
    static let matchRadius: Double = 350

    public init(platforms: [PlatformExitInfo], attribution: String? = nil, generatedAt: Date? = nil) {
        self.platforms = platforms
        self.attribution = attribution
        self.generatedAt = generatedAt
    }

    private struct Document: Decodable {
        var platforms: [PlatformExitInfo]
        var attribution: String?
        var generatedAt: String?
    }

    /// Reads either a plain array of platforms or the generated document
    /// (`{"generatedAt": …, "attribution": …, "platforms": [...]}`).
    public static func load(from data: Data) throws -> ExitDatabase {
        let decoder = JSONDecoder()
        if let document = try? decoder.decode(Document.self, from: data) {
            let date = document.generatedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
            return ExitDatabase(platforms: document.platforms, attribution: document.attribution, generatedAt: date)
        }
        return ExitDatabase(platforms: try decoder.decode([PlatformExitInfo].self, from: data))
    }

    /// Platforms at `station` served by `line`, best match first: entries recorded by the user,
    /// then platforms signed with `platformNumber`, then the nearest.
    public func platforms(at station: Place, line: String, platformNumber: String? = nil) -> [PlatformExitInfo] {
        let wanted = PlatformExitInfo.normalizeLine(line)
        return platforms
            .filter { $0.serves(normalizedLine: wanted) && matches(station: station, info: $0) }
            .sorted { a, b in
                if a.userContributed != b.userContributed { return a.userContributed }
                let na = a.hasPlatformNumber(platformNumber), nb = b.hasPlatformNumber(platformNumber)
                if na != nb { return na }
                return distance(station, a) < distance(station, b)
            }
    }

    /// Stations of a journey's train rides where the exit data shows no lift or ramp, or only for some of
    /// the line's platforms there. The timetable is asked for step-free connections, but doesn't reliably keep
    /// to it. Trams, buses and ferries board at street level and aren't listed.
    public func stepFreeUnconfirmed(in journey: Journey) -> [String] {
        var names: [String] = []
        for leg in journey.legs where leg.isTransit {
            guard let line = leg.line, [.suburban, .subway, .regional, .express].contains(line.product) else { continue }
            for station in [leg.origin, leg.destination] {
                let found = platforms(at: station, line: line.name)
                let confirmed = !found.isEmpty && found.allSatisfy { platform in
                    platform.exits.contains { $0.kind == .elevator || $0.kind == .ramp }
                }
                if !confirmed, !names.contains(station.name) { names.append(station.name) }
            }
        }
        return names
    }

    private func matches(station: Place, info: PlatformExitInfo) -> Bool {
        if StopID.same(station.id, info.stationId) || NameMatch.same(station.name, info.stationName) { return true }
        return distance(station, info) <= Self.matchRadius
    }

    private func distance(_ station: Place, _ info: PlatformExitInfo) -> Double {
        guard let a = station.coordinate, let b = info.center else { return .infinity }
        return a.distance(to: b)
    }
}

extension Coordinate {
    /// Distance in metres; accurate enough within a city.
    public func distance(to other: Coordinate) -> Double {
        let kx = 111_320 * cos(latitude * .pi / 180)
        let dx = (other.longitude - longitude) * kx
        let dy = (other.latitude - latitude) * 110_540
        return (dx * dx + dy * dy).squareRoot()
    }
}

enum NameMatch {
    /// Compares station names loosely: "S+U Alexanderplatz Bhf (Berlin)" matches "Alexanderplatz".
    static func same(_ a: String, _ b: String) -> Bool {
        let na = normalize(a), nb = normalize(b)
        return !na.isEmpty && na == nb
    }

    private static let names = TextCache()

    static func normalize(_ name: String) -> String { names.value(for: name, make: makeNormalized) }

    private static func makeNormalized(_ name: String) -> String {
        var s = name.lowercased()
        if let paren = s.range(of: "(") { s = String(s[..<paren.lowerBound]) }
        // Bus stop points: "Rathaus Steglitz [Schloßstr.]".
        if let bracket = s.range(of: "[") { s = String(s[..<bracket.lowerBound]) }
        s = s.trimmingCharacters(in: .whitespaces)
        for prefix in ["s+u ", "s ", "u "] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        for suffix in [" bhf", " bahnhof"] where s.hasSuffix(suffix) {
            s.removeLast(suffix.count)
        }
        return s
            .replacingOccurrences(of: "str.", with: "straße")
            .replacingOccurrences(of: "strasse", with: "straße")
            .trimmingCharacters(in: .whitespaces)
    }
}

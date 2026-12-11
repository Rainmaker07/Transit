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

    public init(
        id: String = UUID().uuidString,
        name: String,
        position: Double,
        kind: ExitKind = .stairs,
        leadsTo: [String] = [],
        transfers: [String] = []
    ) {
        self.id = id
        self.name = name
        self.position = min(max(position, 0), 1)
        self.kind = kind
        self.leadsTo = leadsTo
        self.transfers = transfers
    }

    private enum CodingKeys: String, CodingKey { case id, name, position, kind, leadsTo, transfers }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decode(String.self, forKey: .name)
        position = min(max(try c.decode(Double.self, forKey: .position), 0), 1)
        kind = try c.decodeIfPresent(ExitKind.self, forKey: .kind) ?? .stairs
        leadsTo = try c.decodeIfPresent([String].self, forKey: .leadsTo) ?? []
        transfers = try c.decodeIfPresent([String].self, forKey: .transfers) ?? []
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
        userContributed: Bool = false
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
    }

    private enum CodingKeys: String, CodingKey {
        case id, stationId, stationName, lines, towardsStopId, towardsStopName, exits, verified, notes, userContributed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stationId = try c.decode(String.self, forKey: .stationId)
        lines = try c.decode([String].self, forKey: .lines)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "\(stationId)-\(lines.joined(separator: "+"))"
        stationName = try c.decode(String.self, forKey: .stationName)
        towardsStopId = try c.decodeIfPresent(String.self, forKey: .towardsStopId)
        towardsStopName = try c.decode(String.self, forKey: .towardsStopName)
        exits = try c.decode([PlatformExit].self, forKey: .exits)
        verified = try c.decodeIfPresent(Bool.self, forKey: .verified) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        userContributed = try c.decodeIfPresent(Bool.self, forKey: .userContributed) ?? false
    }

    public func serves(line: String) -> Bool {
        lines.contains { Self.normalizeLine($0) == Self.normalizeLine(line) }
    }

    static func normalizeLine(_ name: String) -> String {
        name.replacingOccurrences(of: " ", with: "").uppercased()
    }
}

/// All known platform exit layouts.
public struct ExitDatabase: Sendable {
    public var platforms: [PlatformExitInfo]

    public init(platforms: [PlatformExitInfo]) {
        self.platforms = platforms
    }

    public static func load(from data: Data) throws -> ExitDatabase {
        ExitDatabase(platforms: try JSONDecoder().decode([PlatformExitInfo].self, from: data))
    }

    /// Platforms at `station` served by `line`. Entries recorded by the user come first,
    /// so that they win over bundled data for the same platform.
    public func platforms(at station: Place, line: String) -> [PlatformExitInfo] {
        platforms
            .filter { $0.serves(line: line) && matches(station: station, info: $0) }
            .sorted { $0.userContributed && !$1.userContributed }
    }

    private func matches(station: Place, info: PlatformExitInfo) -> Bool {
        StopID.same(station.id, info.stationId) || NameMatch.same(station.name, info.stationName)
    }
}

enum NameMatch {
    /// Compares station names loosely: "S+U Alexanderplatz Bhf (Berlin)" matches "Alexanderplatz".
    static func same(_ a: String, _ b: String) -> Bool {
        let na = normalize(a), nb = normalize(b)
        return !na.isEmpty && na == nb
    }

    static func normalize(_ name: String) -> String {
        var s = name.lowercased()
        if let paren = s.range(of: "(") { s = String(s[..<paren.lowerBound]) }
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

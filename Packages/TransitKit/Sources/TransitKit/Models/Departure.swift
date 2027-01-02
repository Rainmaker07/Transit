import Foundation

public struct Departure: Decodable, Hashable, Identifiable, Sendable {
    public var tripId: String
    public var stop: Place?
    public var when: Date?
    public var plannedWhen: Date?
    /// Delay in seconds.
    public var delay: Int?
    public var platform: String?
    public var plannedPlatform: String?
    public var direction: String?
    public var line: Line?
    public var cancelled: Bool
    /// Notes on the run, including disruptions; only when asked for.
    public var remarks: [Remark]?
    /// How full the vehicle is expected to be, when the timetable says.
    public var loadFactor: String?

    public var id: String { "\(tripId)@\(plannedWhen?.timeIntervalSince1970 ?? 0)" }
    public var bestTime: Date? { when ?? plannedWhen }
    public var platformChanged: Bool {
        platform != nil && plannedPlatform != nil && platform != plannedPlatform
    }

    private enum CodingKeys: String, CodingKey {
        case tripId, stop, when, plannedWhen, delay, platform, plannedPlatform, direction, line, cancelled, remarks
        case loadFactor
    }

    public init(
        tripId: String,
        when: Date? = nil,
        plannedWhen: Date? = nil,
        direction: String? = nil,
        line: Line? = nil,
        stop: Place? = nil,
        cancelled: Bool = false,
        remarks: [Remark]? = nil
    ) {
        self.tripId = tripId
        self.when = when
        self.plannedWhen = plannedWhen ?? when
        self.direction = direction
        self.line = line
        self.stop = stop
        self.cancelled = cancelled
        self.remarks = remarks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tripId = try c.decode(String.self, forKey: .tripId)
        stop = try c.decodeIfPresent(Place.self, forKey: .stop)
        when = try c.decodeIfPresent(Date.self, forKey: .when)
        plannedWhen = try c.decodeIfPresent(Date.self, forKey: .plannedWhen)
        delay = try c.decodeIfPresent(Int.self, forKey: .delay)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        plannedPlatform = try c.decodeIfPresent(String.self, forKey: .plannedPlatform)
        direction = try c.decodeIfPresent(String.self, forKey: .direction).map(ShortName.withoutCity)
        line = try c.decodeIfPresent(Line.self, forKey: .line)
        cancelled = try c.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
        remarks = try? c.decodeIfPresent([Remark].self, forKey: .remarks)
        loadFactor = try? c.decodeIfPresent(String.self, forKey: .loadFactor)
    }
}

/// The departures endpoint answers `{ "departures": [...] }` in v6 and a bare array in older versions.
struct DeparturesResponse: Decodable {
    var departures: [Departure]

    private enum CodingKeys: String, CodingKey { case departures }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: CodingKeys.self),
           let list = try? c.decode([Departure].self, forKey: .departures) {
            departures = list
        } else {
            departures = try decoder.singleValueContainer().decode([Departure].self)
        }
    }
}

import Foundation

/// How full a bus or train is expected to be, from the timetable's load factor.
public enum Occupancy: Int, Comparable, Hashable, Sendable {
    case low = 1, high, veryHigh, full

    public init?(loadFactor: String?) {
        switch loadFactor?.lowercased() {
        case "low", "low-to-medium", "medium": self = .low
        case "high": self = .high
        case "very-high": self = .veryHigh
        case "exceptionally-high", "full": self = .full
        default: return nil
        }
    }

    /// From a remark of the timetable such as "high occupancy expected" (also "very high", "low",
    /// "medium", "exceptionally high"), as the BVG app shows them; nil for any other remark.
    public init?(remark: Remark) {
        let text = [remark.summary, remark.text].compactMap { $0 }.joined(separator: " ").lowercased()
        guard text.contains("occupancy") || text.contains("auslastung") else { return nil }
        if text.contains("exceptionally") || text.contains("full") || text.contains("sehr hohe") && text.contains("extrem") { self = .full }
        else if text.contains("very high") || text.contains("sehr hohe") || text.contains("sehr hoch") { self = .veryHigh }
        else if text.contains("high") || text.contains("hohe") || text.contains("hoch") { self = .high }
        else if text.contains("low") || text.contains("medium") || text.contains("niedrig") || text.contains("mittel") || text.contains("geringe") { self = .low }
        else { return nil }
    }

    public static func < (a: Occupancy, b: Occupancy) -> Bool { a.rawValue < b.rawValue }

    /// "Seats free", "Busy", "Very busy", "Full".
    public var label: String {
        switch self {
        case .low: return "Seats free"
        case .high: return "Busy"
        case .veryHigh: return "Very busy"
        case .full: return "Full"
        }
    }

    /// How many of three people to fill in.
    public var level: Int { min(rawValue, 3) }
}

extension Leg {
    /// The fullest the ride is expected to get between boarding and getting off.
    public var occupancy: Occupancy? {
        let stops = (stopovers ?? []).dropLast().compactMap { Occupancy(loadFactor: $0.loadFactor) }
        return stops.max() ?? Occupancy(loadFactor: loadFactor) ?? (remarks ?? []).compactMap(Occupancy.init(remark:)).max()
    }
}

extension Departure {
    public var occupancy: Occupancy? {
        Occupancy(loadFactor: loadFactor) ?? (remarks ?? []).compactMap(Occupancy.init(remark:)).max()
    }
}

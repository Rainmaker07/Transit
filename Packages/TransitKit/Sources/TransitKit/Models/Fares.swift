import Foundation

/// A ticket the timetable offers for a journey, e.g. "Berlin AB Einzelfahrausweis".
public struct Ticket: Codable, Hashable, Sendable {
    public var name: String
    /// In euros.
    public var price: Double?
    public var tariff: String?
    /// Fare zones, e.g. "AB".
    public var coverage: String?
    /// e.g. "adult", "reduced".
    public var variant: String?

    public init(name: String, price: Double? = nil, tariff: String? = nil, coverage: String? = nil, variant: String? = nil) {
        self.name = name
        self.price = price
        self.tariff = tariff
        self.coverage = coverage
        self.variant = variant
    }

    private enum CodingKeys: String, CodingKey { case name, price, tariff, coverage, variant }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "Ticket"
        if let number = try? c.decodeIfPresent(Double.self, forKey: .price) {
            price = number
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .price) {
            price = Double(text.replacingOccurrences(of: ",", with: "."))
        } else {
            price = nil
        }
        tariff = try? c.decodeIfPresent(String.self, forKey: .tariff)
        coverage = try? c.decodeIfPresent(String.self, forKey: .coverage)
        variant = try? c.decodeIfPresent(String.self, forKey: .variant)
    }

    var isSingleAdult: Bool {
        let lower = name.lowercased()
        let reduced = (variant?.lowercased().contains("reduc") ?? false) || lower.contains("ermäßig") || lower.contains("reduced")
        let single = lower.contains("einzel") || lower.contains("single") || lower.contains("kurzstrecke") || lower.contains("short")
        return single && !reduced
    }
}

/// The VBB fare zones: A inside the Ringbahn, B the rest of Berlin, C the surroundings.
public enum FareZones {
    /// Ringbahn stations, in order round the ring.
    static let ring: [(Double, Double)] = [
        (52.5010, 13.2834), (52.4961, 13.2905), (52.4888, 13.3006), (52.4797, 13.3125), (52.4776, 13.3285),
        (52.4782, 13.3428), (52.4794, 13.3519), (52.4753, 13.3653), (52.4701, 13.3857), (52.4673, 13.4312),
        (52.4693, 13.4426), (52.4728, 13.4555), (52.4935, 13.4616), (52.5031, 13.4693), (52.5136, 13.4753),
        (52.5240, 13.4648), (52.5292, 13.4554), (52.5408, 13.4383), (52.5447, 13.4271), (52.5492, 13.4146),
        (52.5487, 13.3884), (52.5428, 13.3662), (52.5362, 13.3436), (52.5344, 13.3290), (52.5306, 13.2996),
        (52.5182, 13.2838), (52.5073, 13.2836),
    ]

    /// A rough outline of Berlin's city limits; good to a kilometre or so.
    static let berlin: [(Double, Double)] = [
        (52.661, 13.235), (52.675, 13.300), (52.650, 13.370), (52.640, 13.450), (52.660, 13.500),
        (52.620, 13.540), (52.580, 13.590), (52.540, 13.640), (52.500, 13.660), (52.480, 13.700),
        (52.440, 13.760), (52.390, 13.700), (52.340, 13.640), (52.380, 13.560), (52.390, 13.480),
        (52.375, 13.410), (52.376, 13.355), (52.400, 13.310), (52.418, 13.235), (52.400, 13.170), (52.395, 13.100),
        (52.440, 13.120), (52.500, 13.130), (52.560, 13.120), (52.600, 13.180), (52.630, 13.200),
    ]

    public static func zone(of coordinate: Coordinate) -> String {
        let point = (coordinate.latitude, coordinate.longitude)
        if contains(ring, point) { return "A" }
        if contains(berlin, point) { return "B" }
        return "C"
    }

    /// The zones a journey passes through, as sold: "AB", "BC" or "ABC".
    public static func coverage(of journey: Journey) -> String? {
        var zones = Set<String>()
        for leg in journey.legs {
            let points = [leg.origin.coordinate, leg.destination.coordinate] + (leg.stopovers ?? []).map(\.stop.coordinate)
            for point in points.compactMap({ $0 }) { zones.insert(zone(of: point)) }
        }
        guard !zones.isEmpty else { return nil }
        if zones.contains("C") { return zones.contains("A") ? "ABC" : "BC" }
        return "AB"
    }

    static func contains(_ polygon: [(Double, Double)], _ point: (Double, Double)) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let (yi, xi) = polygon[i], (yj, xj) = polygon[j]
            if (yi > point.0) != (yj > point.0),
               point.1 < (xj - xi) * (point.0 - yi) / (yj - yi) + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

/// Which ticket a journey needs.
public struct FareAdvice: Hashable, Sendable {
    /// "AB", "BC", "ABC" or nil when unknown.
    public var zones: String?
    /// The cheapest single ticket for an adult, from the timetable.
    public var ticket: Ticket?
    /// True when the zones were worked out on the device rather than given by the timetable.
    public var estimated: Bool
    /// Whether a Deutschlandticket is valid: no ICE, IC or EC on the way.
    public var deutschlandticketValid: Bool

    public static func of(_ journey: Journey) -> FareAdvice {
        let singles = (journey.tickets ?? []).filter(\.isSingleAdult)
        let ticket = singles.min { ($0.price ?? .infinity) < ($1.price ?? .infinity) }
        let zones = ticket?.coverage ?? FareZones.coverage(of: journey)
        return FareAdvice(
            zones: zones,
            ticket: ticket,
            estimated: ticket?.coverage == nil,
            deutschlandticketValid: !journey.transitLegs.contains { $0.line?.product == .express }
        )
    }

    /// One line for the connection: "Berlin AB · €3.80" or "Covered by your Deutschlandticket".
    public func summary(hasDeutschlandticket: Bool) -> String {
        if hasDeutschlandticket {
            return deutschlandticketValid ? "Covered by your Deutschlandticket" : "Needs a long-distance ticket on top of your Deutschlandticket"
        }
        var parts: [String] = []
        if let ticket, ticket.name.lowercased().contains("kurzstrecke") {
            parts.append("Short trip (Kurzstrecke)")
        } else if let zones {
            parts.append("Berlin \(zones)")
        }
        if let price = ticket?.price {
            parts.append(String(format: "€%.2f", price))
        }
        if !deutschlandticketValid { parts.append("plus a long-distance ticket") }
        return parts.isEmpty ? "Ticket: see VBB" : parts.joined(separator: " · ")
    }
}

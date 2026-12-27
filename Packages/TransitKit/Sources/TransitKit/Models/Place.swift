import Foundation

public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Which kinds of transport serve a stop.
public struct Products: Codable, Hashable, Sendable {
    public var suburban = false
    public var subway = false
    public var tram = false
    public var bus = false
    public var ferry = false
    public var express = false
    public var regional = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        suburban = try c.decodeIfPresent(Bool.self, forKey: .suburban) ?? false
        subway = try c.decodeIfPresent(Bool.self, forKey: .subway) ?? false
        tram = try c.decodeIfPresent(Bool.self, forKey: .tram) ?? false
        bus = try c.decodeIfPresent(Bool.self, forKey: .bus) ?? false
        ferry = try c.decodeIfPresent(Bool.self, forKey: .ferry) ?? false
        express = try c.decodeIfPresent(Bool.self, forKey: .express) ?? false
        regional = try c.decodeIfPresent(Bool.self, forKey: .regional) ?? false
    }

    /// The products in display order.
    public var all: [Product] {
        var result: [Product] = []
        if suburban { result.append(.suburban) }
        if subway { result.append(.subway) }
        if tram { result.append(.tram) }
        if bus { result.append(.bus) }
        if ferry { result.append(.ferry) }
        if regional { result.append(.regional) }
        if express { result.append(.express) }
        return result
    }
}

/// A stop, station, address or point of interest, as returned by the API.
public struct Place: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case stop, station, location
    }

    public var kind: Kind
    public var id: String
    public var name: String
    public var address: String?
    public var coordinate: Coordinate?
    public var products: Products?
    /// Distance in metres, only set by the nearby-stops endpoint.
    public var distance: Int?
    public var isPointOfInterest: Bool
    /// The lines serving a stop, when the search asked for them.
    public var lines: [Line]?

    public var isStop: Bool { kind != .location }

    public init(
        kind: Kind,
        id: String,
        name: String,
        address: String? = nil,
        coordinate: Coordinate? = nil,
        products: Products? = nil,
        distance: Int? = nil,
        isPointOfInterest: Bool = false
    ) {
        self.kind = kind
        self.id = id
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.products = products
        self.distance = distance
        self.isPointOfInterest = isPointOfInterest
    }

    /// Whether this stands for where the user is, rather than one place.
    public var isCurrentLocation: Bool { id == "current-location" }

    /// A place for the device's current position.
    public static func currentLocation(_ coordinate: Coordinate) -> Place {
        Place(
            kind: .location,
            id: "current-location",
            name: "Current Location",
            address: "Current Location",
            coordinate: coordinate
        )
    }

    private enum CodingKeys: String, CodingKey {
        case type, id, name, address, location, latitude, longitude, products, distance, poi, lines
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decodeIfPresent(String.self, forKey: .type) ?? "location"
        kind = Kind(rawValue: type) ?? .location
        address = try c.decodeIfPresent(String.self, forKey: .address)
        name = Self.displayName(try c.decodeIfPresent(String.self, forKey: .name) ?? address ?? "Unknown")
        products = try c.decodeIfPresent(Products.self, forKey: .products)
        distance = try c.decodeIfPresent(Int.self, forKey: .distance)
        isPointOfInterest = try c.decodeIfPresent(Bool.self, forKey: .poi) ?? false
        lines = try? c.decodeIfPresent([Line].self, forKey: .lines)

        // Stops nest their position under "location"; addresses carry it at the top level.
        if let nested = try? c.decodeIfPresent(Coordinate.self, forKey: .location) {
            coordinate = nested
        } else if let lat = try c.decodeIfPresent(Double.self, forKey: .latitude),
                  let lon = try c.decodeIfPresent(Double.self, forKey: .longitude) {
            coordinate = Coordinate(latitude: lat, longitude: lon)
        } else {
            coordinate = nil
        }

        if let id = try? c.decodeIfPresent(String.self, forKey: .id) {
            self.id = id
        } else if let coordinate {
            self.id = "\(coordinate.latitude),\(coordinate.longitude)"
        } else {
            self.id = name
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind.rawValue, forKey: .type)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(address, forKey: .address)
        try c.encodeIfPresent(coordinate?.latitude, forKey: .latitude)
        try c.encodeIfPresent(coordinate?.longitude, forKey: .longitude)
        try c.encodeIfPresent(products, forKey: .products)
        try c.encodeIfPresent(distance, forKey: .distance)
        if isPointOfInterest { try c.encode(true, forKey: .poi) }
        try c.encodeIfPresent(lines, forKey: .lines)
    }

    /// Drops the " (Berlin)" the API appends to every Berlin stop name.
    static func displayName(_ raw: String) -> String {
        var name = raw
        // Called for every stop of every answer; most names need no change.
        if !raw.utf8.contains(UInt8(ascii: "(")), !raw.contains("  "), raw.first != " ", raw.last != " " { return raw }
        for suffix in [" (Berlin)", " (Bln)", "(Bln)", "(Berlin)"] {
            name = name.replacingOccurrences(of: suffix, with: "")
        }
        return name.replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Query parameters naming this place as `from`, `to` or `via` of a journey search.
    public func journeyQueryItems(prefix: String) -> [URLQueryItem] {
        if isStop {
            return [URLQueryItem(name: prefix, value: id)]
        }
        guard let coordinate else { return [] }
        var items = [
            URLQueryItem(name: "\(prefix).latitude", value: String(coordinate.latitude)),
            URLQueryItem(name: "\(prefix).longitude", value: String(coordinate.longitude)),
        ]
        if isPointOfInterest {
            items.append(URLQueryItem(name: "\(prefix).id", value: id))
            items.append(URLQueryItem(name: "\(prefix).name", value: name))
        } else {
            items.append(URLQueryItem(name: "\(prefix).address", value: address ?? name))
        }
        return items
    }
}

public enum StopID {
    /// Reduces the different spellings of a Berlin stop id ("900100003",
    /// "de:11000:900100003", "de:11000:900100003::2") to the 9-digit HAFAS id.
    public static func normalize(_ id: String) -> String {
        if !id.contains(":") { return id }
        for part in id.split(separator: ":") where part.count == 9 && part.hasPrefix("900") {
            return String(part)
        }
        return id
    }

    public static func same(_ a: String, _ b: String) -> Bool {
        normalize(a) == normalize(b)
    }
}

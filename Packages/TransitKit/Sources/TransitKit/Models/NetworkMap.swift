import Foundation

/// The S-Bahn, U-Bahn and tram network bundled with the app, for the offline map.
public struct NetworkMap: Decodable, Sendable {
    public struct Line: Decodable, Hashable, Identifiable, Sendable {
        public var name: String
        public var product: Product
        /// Track pieces, each a list of coordinates.
        public var paths: [[Coordinate]]
        public var id: String { name }

        private enum CodingKeys: String, CodingKey { case name, product, paths }

        public init(name: String, product: Product, paths: [[Coordinate]]) {
            self.name = name
            self.product = product
            self.paths = paths
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            product = try c.decode(Product.self, forKey: .product)
            // [[lat, lon], …] per path, to keep the file small.
            let raw = try c.decode([[[Double]]].self, forKey: .paths)
            paths = raw.map { path in
                path.compactMap { $0.count == 2 ? Coordinate(latitude: $0[0], longitude: $0[1]) : nil }
            }
        }
    }

    public struct Station: Decodable, Hashable, Identifiable, Sendable {
        public var name: String
        public var lat: Double
        public var lon: Double
        public var lines: [String]
        public var id: String { "\(name)@\(lat),\(lon)" }
        public var coordinate: Coordinate { Coordinate(latitude: lat, longitude: lon) }

        public init(name: String, coordinate: Coordinate, lines: [String]) {
            self.name = name
            lat = coordinate.latitude
            lon = coordinate.longitude
            self.lines = lines
        }
    }

    public var lines: [Line]
    public var stations: [Station]
    public var attribution: String?
    public var generatedAt: String?

    public init(lines: [Line], stations: [Station], attribution: String? = nil) {
        self.lines = lines
        self.stations = stations
        self.attribution = attribution
    }

    public static func load(from data: Data) throws -> NetworkMap {
        try JSONDecoder().decode(NetworkMap.self, from: data)
    }

    public var isEmpty: Bool { lines.isEmpty }

    /// Lines of the given kinds.
    public func lines(of products: Set<Product>) -> [Line] {
        lines.filter { products.contains($0.product) }
    }

    /// The station nearest to a point, within `radius` metres.
    public func station(near coordinate: Coordinate, within radius: Double, products: Set<Product>? = nil) -> Station? {
        let allowed: Set<String>? = products.map { wanted in Set(lines.filter { wanted.contains($0.product) }.map(\.name)) }
        return stations
            .filter { station in allowed.map { set in station.lines.contains { set.contains($0) } } ?? true }
            .map { ($0, $0.coordinate.distance(to: coordinate)) }
            .filter { $0.1 <= radius }
            .min { $0.1 < $1.1 }?.0
    }

    /// Stations whose name matches every word typed.
    public func search(_ query: String) -> [Station] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return stations.filter { station in
            let name = station.name.lowercased()
            return words.allSatisfy { name.contains($0) }
        }
    }

    /// The bounding box of all tracks: south-west and north-east corners.
    public var bounds: (southWest: Coordinate, northEast: Coordinate)? {
        let points = lines.flatMap { $0.paths.flatMap { $0 } }
        guard let first = points.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for p in points {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        return (Coordinate(latitude: minLat, longitude: minLon), Coordinate(latitude: maxLat, longitude: maxLon))
    }
}

/// Flat projection for a city-sized map: metres east and south of a reference point.
public struct CityProjection: Sendable {
    public var origin: Coordinate
    private let kx: Double
    private let ky: Double = 110_540

    public init(origin: Coordinate) {
        self.origin = origin
        kx = 111_320 * cos(origin.latitude * .pi / 180)
    }

    /// Metres east (x) and south (y) of the origin, so y grows downwards like the screen.
    public func point(_ c: Coordinate) -> (x: Double, y: Double) {
        ((c.longitude - origin.longitude) * kx, (origin.latitude - c.latitude) * ky)
    }

    public func coordinate(x: Double, y: Double) -> Coordinate {
        Coordinate(latitude: origin.latitude - y / ky, longitude: origin.longitude + x / kx)
    }
}

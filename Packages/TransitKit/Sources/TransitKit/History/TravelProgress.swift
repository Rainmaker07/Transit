import Foundation

/// One station under the different names the timetable gives it ("S+U Yorckstr. (Berlin)", "Yorckstraße").
public enum StationName {
    public static func key(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: " (Berlin)", with: "")
        for prefix in ["S+U ", "S+U-", "S ", "U ", "S-", "U-"] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        s = s.replacingOccurrences(of: " Bhf", with: "")
        s = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        s = s.replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "str.", with: "strasse")
        return s
    }
}

/// What the user has covered of the network: lines ridden and stations stopped at or passed
/// through, per kind of vehicle.
public struct TravelProgress: Sendable {
    public struct LineEntry: Identifiable, Hashable, Sendable {
        public var name: String
        public var rides: Int
        public var id: String { name }
    }

    public struct StationEntry: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        /// Trips that stopped here (got on, off or changed), and trips that only went through.
        public var stopped: Int
        public var passed: Int
        public var coordinate: Coordinate?
    }

    public struct Mode: Identifiable, Sendable {
        /// nil for all kinds together.
        public var product: Product?
        public var lines: [LineEntry]
        public var stations: [StationEntry]
        /// Whether the full list of lines / stations of this kind is known, or only those ridden.
        public var hasLineCatalogue: Bool
        public var hasStationCatalogue: Bool

        public var id: String { product?.rawValue ?? "all" }
        public var linesRidden: Int { lines.filter { $0.rides > 0 }.count }
        public var stoppedCount: Int { stations.filter { $0.stopped > 0 }.count }
        /// Every station the vehicle went through, the ones where the user got on or off included.
        public var passedCount: Int { stations.filter { $0.stopped > 0 || $0.passed > 0 }.count }
    }

    /// S-Bahn, U-Bahn, tram, bus and ferry, in that order.
    public var modes: [Mode]
    /// All kinds together.
    public var all: Mode

    public static let products: [Product] = [.suburban, .subway, .tram, .bus, .ferry]

    public init(trips: [TakenTrip], map: NetworkMap?, busLines: [String] = []) {
        modes = Self.products.map { Self.mode($0, trips: trips, map: map, busLines: busLines) }
        all = Self.mode(nil, trips: trips, map: map, busLines: busLines)
    }

    static func mode(_ product: Product?, trips: [TakenTrip], map: NetworkMap?, busLines: [String]) -> Mode {
        let mapLines = (map?.lines ?? []).filter { line in product.map { $0 == line.product } ?? true }
        let catalogueLines = Set(mapLines.map(\.name))
        let hasLines = product.map { [.suburban, .subway, .tram].contains($0) || ($0 == .bus && !busLines.isEmpty) } ?? false
        let hasStations = product.map { [.suburban, .subway, .tram].contains($0) } ?? (map != nil)

        // Lines.
        var rides: [String: Int] = [:]
        for ride in trips.flatMap(\.rides) where product == nil || ride.product == product {
            if let name = ride.lineName { rides[name.replacingOccurrences(of: " ", with: ""), default: 0] += 1 }
        }
        var lineNames = hasLines ? catalogueLines.union(product == .bus ? busLines : []) : []
        for name in rides.keys { lineNames.insert(name) }
        let lines = lineNames
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { LineEntry(name: $0, rides: rides[$0] ?? 0) }

        // Stations: once per trip.
        var stopped: [String: Int] = [:]
        var passed: [String: Int] = [:]
        var seenNames: [String: String] = [:]
        for trip in trips {
            var stops = Set<String>()
            var through = Set<String>()
            for ride in trip.rides where product == nil || ride.product == product {
                for name in [ride.origin, ride.destination] {
                    let key = StationName.key(name)
                    if seenNames[key] == nil { seenNames[key] = name }
                    stops.insert(key)
                }
                for name in ride.passed ?? [] {
                    let key = StationName.key(name)
                    if seenNames[key] == nil { seenNames[key] = name }
                    through.insert(key)
                }
            }
            for key in stops { stopped[key, default: 0] += 1 }
            for key in through where !stops.contains(key) { passed[key, default: 0] += 1 }
        }
        var entries: [String: StationEntry] = [:]
        if hasStations, let map {
            for station in map.stations where product == nil || station.lines.contains(where: catalogueLines.contains) {
                let key = StationName.key(station.name)
                if entries[key] == nil {
                    entries[key] = StationEntry(id: key, name: station.name, stopped: 0, passed: 0, coordinate: station.coordinate)
                }
            }
        }
        for key in Set(stopped.keys).union(passed.keys) where entries[key] == nil {
            entries[key] = StationEntry(id: key, name: seenNames[key] ?? key, stopped: 0, passed: 0, coordinate: nil)
        }
        for key in entries.keys {
            entries[key]?.stopped = stopped[key] ?? 0
            entries[key]?.passed = passed[key] ?? 0
        }
        let stations = entries.values.sorted { a, b in
            if (a.stopped > 0) != (b.stopped > 0) { return a.stopped > 0 }
            if (a.passed > 0) != (b.passed > 0) { return a.passed > 0 }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return Mode(product: product, lines: lines, stations: stations,
                    hasLineCatalogue: hasLines, hasStationCatalogue: hasStations)
    }
}

/// Every bus line of Berlin, from the list bundled with the app.
public struct BusLineList: Decodable, Sendable {
    public var asOf: String?
    public var source: String?
    public var lines: [String]

    public static func load(from data: Data) -> BusLineList? {
        try? JSONDecoder().decode(BusLineList.self, from: data)
    }
}

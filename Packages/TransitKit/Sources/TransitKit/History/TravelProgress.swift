import Foundation

/// One station under the different names the timetable gives it ("S+U Yorckstr. (Berlin)", "Yorckstraße").
public enum StationName {
    /// The name without "S+U " and "(Berlin)", for showing.
    public static func display(_ name: String) -> String {
        var s = name.replacingOccurrences(of: " (Berlin)", with: "").trimmingCharacters(in: .whitespaces)
        for prefix in ["S+U ", "S+U-", "S ", "U ", "S-", "U-"] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            break
        }
        return s
    }

    /// The two stations of a line that are furthest apart: its ends. Nil for a ring line, where
    /// the ends meet, and for lines with fewer than two known stations.
    public static func termini(of line: String, in map: NetworkMap) -> [String]? {
        let stations = map.stations.filter { $0.lines.contains(line) }
        guard stations.count >= 2 else { return nil }
        var best: (Double, NetworkMap.Station, NetworkMap.Station)?
        for (i, a) in stations.enumerated() {
            for b in stations[(i + 1)...] {
                let d = a.coordinate.distance(to: b.coordinate)
                if best == nil || d > best!.0 { best = (d, a, b) }
            }
        }
        guard let best, best.0 > 800 else { return nil }
        return [display(best.1.name), display(best.2.name)]
    }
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
        /// The two ends of the line, when known.
        public var termini: [String] = []
        /// Where the user rode it towards, most often first.
        public var towards: [String] = []
        public var lastRidden: Date?
        public var id: String { name }
    }

    public struct StationEntry: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        /// Trips that stopped here (got on, off or changed), and trips that only went through.
        public var stopped: Int
        public var passed: Int
        public var coordinate: Coordinate?
        /// The lines that call here, for showing their badges.
        public var lines: [LineRef] = []
    }

    public struct LineRef: Hashable, Sendable {
        public var name: String
        public var product: Product?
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

    public init(trips: [TakenTrip], map: NetworkMap?, busLines: [String] = [], busNetwork: BusNetwork? = nil) {
        // The thousands of bus stops are named and keyed once, not again for every kind of vehicle.
        let catalogue = busNetwork.map(BusCatalogue.init)
        modes = Self.products.map { Self.mode($0, trips: trips, map: map, busLines: busLines, busNetwork: busNetwork, catalogue: catalogue) }
        all = Self.mode(nil, trips: trips, map: map, busLines: busLines, busNetwork: busNetwork, catalogue: catalogue)
    }

    /// Every stop of the bus and ferry lines, by its station key.
    struct BusCatalogue {
        var bus: [String: (name: String, coordinate: Coordinate)] = [:]
        var ferry: [String: (name: String, coordinate: Coordinate)] = [:]
        /// The lines calling at each stop, by station key.
        var busLines: [String: Set<String>] = [:]
        var ferryLines: [String: Set<String>] = [:]

        init(_ network: BusNetwork) {
            for (lineName, line) in network.lines where line.product == "bus" || line.product == "ferry" {
                let isFerry = line.product == "ferry"
                for stop in line.stopList {
                    let key = StationName.key(stop.name)
                    if isFerry { ferryLines[key, default: []].insert(lineName) } else { busLines[key, default: []].insert(lineName) }
                    if isFerry {
                        if ferry[key] == nil { ferry[key] = (StationName.display(stop.name), stop.coordinate) }
                    } else if bus[key] == nil {
                        bus[key] = (StationName.display(stop.name), stop.coordinate)
                    }
                }
            }
        }
    }

    static func mode(_ product: Product?, trips: [TakenTrip], map: NetworkMap?, busLines: [String], busNetwork: BusNetwork? = nil,
                     catalogue: BusCatalogue? = nil) -> Mode {
        let mapLines = (map?.lines ?? []).filter { line in product.map { $0 == line.product } ?? true }
        let catalogueLines = Set(mapLines.map(\.name))
        let busNames = Set(busLines).union(busNetwork?.lines(of: "bus") ?? [])
        let ferryNames = Set(busNetwork?.lines(of: "ferry") ?? [])
        let hasLines = product.map { [.suburban, .subway, .tram].contains($0) || ($0 == .bus && !busNames.isEmpty) || ($0 == .ferry && !ferryNames.isEmpty) } ?? false
        let hasStations = product.map { [.suburban, .subway, .tram].contains($0) || (($0 == .bus || $0 == .ferry) && busNetwork != nil) } ?? (map != nil)
        let wantsBus = product == nil || product == .bus
        let wantsFerry = product == nil || product == .ferry

        // Lines.
        var rides: [String: Int] = [:]
        var directions: [String: [String: Int]] = [:]
        var last: [String: Date] = [:]
        for ride in trips.flatMap(\.rides) where product == nil || ride.product == product {
            if let name = ride.lineName {
                let key = name.replacingOccurrences(of: " ", with: "")
                rides[key, default: 0] += 1
                if let d = ride.direction, !d.isEmpty { directions[key, default: [:]][StationName.display(d), default: 0] += 1 }
                if let when = ride.departure, when > (last[key] ?? .distantPast) { last[key] = when }
            }
        }
        var lineNames = hasLines ? catalogueLines.union(product == .bus ? busNames : []).union(product == .ferry ? ferryNames : []) : []
        for name in rides.keys { lineNames.insert(name) }
        let lines = lineNames
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { name in
                LineEntry(
                    name: name, rides: rides[name] ?? 0,
                    termini: busNetwork?.lines[name]?.termini.map(StationName.display) ?? map.flatMap { StationName.termini(of: name, in: $0) } ?? [],
                    towards: (directions[name] ?? [:]).sorted { $0.value > $1.value }.map(\.key),
                    lastRidden: last[name])
            }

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
                var passedNames = ride.passed ?? []
                if passedNames.isEmpty, ride.product == .bus || ride.product == .ferry, let line = ride.lineName, let net = busNetwork {
                    passedNames = net.stops(on: line.replacingOccurrences(of: " ", with: ""), from: ride.origin, to: ride.destination)
                }
                for name in passedNames {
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
        if hasStations, let busNetwork, wantsBus || wantsFerry {
            let catalogue = catalogue ?? BusCatalogue(busNetwork)
            for (wanted, stops) in [(wantsBus, catalogue.bus), (wantsFerry, catalogue.ferry)] where wanted {
                for (key, stop) in stops where entries[key] == nil {
                    entries[key] = StationEntry(id: key, name: stop.name, stopped: 0, passed: 0, coordinate: stop.coordinate)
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

        // The lines that call at each station: from the rail map, the bus network, and what was ridden.
        var linesAt: [String: [String: Product?]] = [:]
        if hasStations, let map {
            let products = Dictionary(map.lines.map { ($0.name, $0.product) }, uniquingKeysWith: { first, _ in first })
            for station in map.stations {
                let key = StationName.key(station.name)
                guard entries[key] != nil else { continue }
                for name in station.lines {
                    let kind = products[name]
                    if product == nil || kind == product { linesAt[key, default: [:]][name] = .some(kind) }
                }
            }
        }
        if hasStations, let busNetwork {
            let catalogue = catalogue ?? BusCatalogue(busNetwork)
            for (wanted, kind, byStop) in [(wantsBus, Product.bus, catalogue.busLines), (wantsFerry, Product.ferry, catalogue.ferryLines)] where wanted {
                for (key, names) in byStop where entries[key] != nil {
                    for name in names { linesAt[key, default: [:]][name] = .some(kind) }
                }
            }
        }
        for trip in trips {
            for ride in trip.rides where product == nil || ride.product == product {
                guard let name = ride.lineName else { continue }
                let line = name.replacingOccurrences(of: " ", with: "")
                for station in [ride.origin, ride.destination] {
                    let key = StationName.key(station)
                    if entries[key] != nil { linesAt[key, default: [:]][line] = .some(ride.product) }
                }
            }
        }
        for (key, byName) in linesAt {
            entries[key]?.lines = byName
                .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map { LineRef(name: $0.key, product: $0.value) }
        }

        // Most visits first; then the stations only passed through, most often first; then the rest by name.
        let stations = entries.values.sorted { a, b in
            if a.stopped != b.stopped { return a.stopped > b.stopped }
            if a.passed != b.passed { return a.passed > b.passed }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return Mode(product: product, lines: lines, stations: stations,
                    hasLineCatalogue: hasLines, hasStationCatalogue: hasStations)
    }
}

/// Bus and ferry lines with their stops in order, from OpenStreetMap and the VBB timetable file.
public struct BusNetwork: Decodable, Sendable {
    public struct Line: Decodable, Sendable {
        public var product: String
        public var termini: [String]
        /// Name, latitude, longitude.
        public var stops: [[StopValue]]

        public var stopNames: [String] { stops.compactMap { $0.first?.string } }
        public var stopList: [(name: String, coordinate: Coordinate)] {
            stops.compactMap { s in
                guard s.count == 3, let name = s[0].string, let lat = s[1].number, let lon = s[2].number else { return nil }
                return (name, Coordinate(latitude: lat, longitude: lon))
            }
        }
    }

    /// A string or a number, as the file mixes both in a stop.
    public struct StopValue: Decodable, Sendable {
        public var string: String?
        public var number: Double?
        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            string = try? c.decode(String.self)
            number = try? c.decode(Double.self)
        }
    }

    public var lines: [String: Line]

    public init(lines: [String: Line] = [:]) { self.lines = lines }

    public static func load(from data: Data) -> BusNetwork? {
        try? JSONDecoder().decode(BusNetwork.self, from: data)
    }

    public func lines(of product: String) -> [String] { lines.filter { $0.value.product == product }.map(\.key) }

    /// The stops a vehicle passes between two stops of a line, in either direction, ends included.
    public func stops(on line: String, from origin: String, to destination: String) -> [String] {
        guard let names = lines[line]?.stopNames else { return [] }
        let keys = names.map(StationName.key)
        guard let a = keys.firstIndex(of: StationName.key(origin)),
              let b = keys.lastIndex(of: StationName.key(destination)) ?? keys.firstIndex(of: StationName.key(destination)) else { return [] }
        return a <= b ? Array(names[a...b]) : Array(names[b...a].reversed())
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

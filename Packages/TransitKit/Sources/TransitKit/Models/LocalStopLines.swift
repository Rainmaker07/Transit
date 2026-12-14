import Foundation

/// The lines at a stop, worked out from the network data bundled with the app,
/// so the station search doesn't have to ask the timetable server for them on every keystroke.
public struct LocalStopLines: Sendable {
    struct Entry: Sendable {
        var coordinate: Coordinate
        var line: Line
        /// How far from a found stop this entry may lie and still count as the same stop.
        var reach: Double
    }

    private var cells: [Int: [Entry]] = [:]
    private static let cellSize = 0.005   // about 500 m

    public init(rail: NetworkMap?, bus: BusNetwork?) {
        if let rail {
            let products = Dictionary(rail.lines.map { ($0.name, $0.product) }, uniquingKeysWith: { a, _ in a })
            for station in rail.stations {
                for name in station.lines {
                    add(Entry(coordinate: station.coordinate,
                              line: Line(name: name, product: products[name]),
                              reach: 250))
                }
            }
        }
        if let bus {
            for (name, line) in bus.lines {
                let product = Product(rawValue: line.product) ?? .bus
                for stop in line.stopList {
                    add(Entry(coordinate: stop.coordinate, line: Line(name: name, product: product), reach: 150))
                }
            }
        }
    }

    private static func cell(_ c: Coordinate) -> (Int, Int) {
        (Int((c.latitude / cellSize).rounded(.down)), Int((c.longitude / cellSize).rounded(.down)))
    }

    private static func key(_ x: Int, _ y: Int) -> Int { x &* 100_003 &+ y }

    private mutating func add(_ entry: Entry) {
        let (x, y) = Self.cell(entry.coordinate)
        cells[Self.key(x, y), default: []].append(entry)
    }

    /// The lines at a stop, of the kinds the stop says it serves; nil when none are known here.
    public func lines(for place: Place) -> [Line]? {
        guard place.isStop, let at = place.coordinate else { return nil }
        let (x, y) = Self.cell(at)
        var found: [String: Line] = [:]
        for dx in -1...1 {
            for dy in -1...1 {
                for entry in cells[Self.key(x + dx, y + dy)] ?? [] where entry.coordinate.distance(to: at) <= entry.reach {
                    if let products = place.products, let product = entry.line.product, !products.serves(product) { continue }
                    found[entry.line.name] = found[entry.line.name] ?? entry.line
                }
            }
        }
        return found.isEmpty ? nil : Array(found.values)
    }
}

extension Products {
    /// Whether a stop with these products is served by that kind of line.
    public func serves(_ product: Product) -> Bool {
        switch product {
        case .suburban: return suburban
        case .subway: return subway
        case .tram: return tram
        case .bus: return bus
        case .ferry: return ferry
        case .express: return express
        case .regional: return regional
        }
    }
}

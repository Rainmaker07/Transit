import XCTest
@testable import TransitKit

final class LocalStopLinesTests: XCTestCase {
    private let wittenbergplatz = Coordinate(latitude: 52.5017, longitude: 13.3431)

    private func index() -> LocalStopLines {
        let rail = NetworkMap(
            lines: [NetworkMap.Line(name: "U1", product: .subway, paths: []),
                    NetworkMap.Line(name: "U2", product: .subway, paths: [])],
            stations: [NetworkMap.Station(name: "Wittenbergplatz", coordinate: wittenbergplatz, lines: ["U1", "U2"]),
                       NetworkMap.Station(name: "Far away", coordinate: Coordinate(latitude: 52.52, longitude: 13.40), lines: ["U5"])])
        let json = """
        {"lines": {"M19": {"product": "bus", "termini": ["A", "B"],
                           "stops": [["U Wittenbergplatz", 52.5019, 13.3428], ["Elsewhere", 52.49, 13.30]]}}}
        """
        return LocalStopLines(rail: rail, bus: BusNetwork.load(from: Data(json.utf8)))
    }

    func testFindsRailAndBusLinesAtTheStop() {
        let place = Place(kind: .station, id: "900056101", name: "U Wittenbergplatz", coordinate: wittenbergplatz)
        let names = Set(index().lines(for: place)?.map(\.name) ?? [])
        XCTAssertEqual(names, ["U1", "U2", "M19"])
        XCTAssertEqual(index().lines(for: place)?.first { $0.name == "U1" }?.product, .subway)
    }

    func testKeepsToTheKindsTheStopServes() {
        var products = Products()
        products.subway = true
        let place = Place(kind: .station, id: "1", name: "U Wittenbergplatz", coordinate: wittenbergplatz, products: products)
        XCTAssertEqual(Set(index().lines(for: place)?.map(\.name) ?? []), ["U1", "U2"])
    }

    func testAddressesAndFarStopsGetNoLines() {
        let address = Place(kind: .location, id: "a", name: "Somewhere 1", coordinate: wittenbergplatz)
        XCTAssertNil(index().lines(for: address))
        let far = Place(kind: .stop, id: "b", name: "Nowhere", coordinate: Coordinate(latitude: 52.40, longitude: 13.10))
        XCTAssertNil(index().lines(for: far))
    }
}

import XCTest
@testable import TransitKit

final class PlaceRankingTests: XCTestCase {
    private let here = Coordinate(latitude: 52.5000, longitude: 13.3700)

    private func stop(_ id: String, _ name: String, lat: Double = 52.40, lon: Double = 13.06, lines: [Line]? = nil) -> Place {
        var place = Place(kind: .stop, id: id, name: name, coordinate: Coordinate(latitude: lat, longitude: lon))
        place.lines = lines
        return place
    }

    func testMatchesWordPrefixes() {
        let platz = stop("900100020", "S+U Potsdamer Platz Bhf")
        XCTAssertTrue(PlaceRanking.matches(platz, query: "pots"))
        XCTAssertTrue(PlaceRanking.matches(platz, query: "pots pl"))
        XCTAssertTrue(PlaceRanking.matches(platz, query: "Platz"))
        XCTAssertFalse(PlaceRanking.matches(platz, query: "dam"))
        XCTAssertTrue(PlaceRanking.matches(stop("1", "Schöneberg"), query: "schone"))
        XCTAssertTrue(PlaceRanking.matches(stop("2", "Straße der Pariser Kommune"), query: "strasse"))
        XCTAssertFalse(PlaceRanking.matches(stop("3", "Anything"), query: "  "))
    }

    func testFrequentFirstThenNearbyThenServerOrder() {
        let hbf = stop("900230999", "S Potsdam Hauptbahnhof")
        let pirsch = stop("900230006", "Potsdam, Pirschheide Bhf")
        let platz = stop("900100020", "S+U Potsdamer Platz Bhf", lat: 52.5096, lon: 13.3759)
        let used = stop("900230007", "Potsdam, Rehbrücke Bhf")
        let ranked = PlaceRanking.rank(
            query: "pots",
            remote: [hbf, pirsch, platz, used],
            usage: [PlaceRanking.usageKey(used): 3],
            location: here
        )
        XCTAssertEqual(ranked.map(\.name), [used.name, platz.name, hbf.name, pirsch.name])
    }

    func testKnownPlacesShowBeforeTheServerAnswers() {
        let home = stop("900120003", "S Ostkreuz")
        let other = stop("900100003", "S+U Alexanderplatz")
        let ranked = PlaceRanking.rank(query: "ost", remote: [], known: [home, other],
                                       usage: [PlaceRanking.usageKey(home): 1])
        XCTAssertEqual(ranked.map(\.name), ["S Ostkreuz"])
    }

    func testServerCopyWithLinesReplacesStoredCopy() {
        let stored = stop("de:11000:900100020", "S+U Potsdamer Platz Bhf")
        let fresh = stop("900100020", "S+U Potsdamer Platz Bhf", lines: [Line(name: "U2", product: .subway)])
        let ranked = PlaceRanking.rank(query: "pots", remote: [fresh], known: [stored],
                                       usage: [PlaceRanking.usageKey(stored): 2])
        XCTAssertEqual(ranked.count, 1)
        XCTAssertEqual(ranked.first?.lines?.first?.name, "U2")
    }

    func testFuzzyServerMatchesGoLast() {
        let fuzzy = stop("1", "Botschaft")
        let exact = stop("2", "Potsdamer Str.")
        let ranked = PlaceRanking.rank(query: "pots", remote: [fuzzy, exact])
        XCTAssertEqual(ranked.map(\.name), ["Potsdamer Str.", "Botschaft"])
    }

    func testLinesInNetworkOrder() {
        let lines = [Line(name: "M48", product: .bus), Line(name: "200", product: .bus), Line(name: "U2", product: .subway),
                     Line(name: "S25", product: .suburban), Line(name: "S1", product: .suburban), Line(name: "RE1", product: .regional),
                     Line(name: "U2", product: .subway)]
        XCTAssertEqual(PlaceRanking.sortedLines(lines).map(\.name), ["S1", "S25", "U2", "200", "M48", "RE1"])
    }

    func testDecodesLinesOfStops() throws {
        let json = """
        {"type": "stop", "id": "900100020", "name": "S+U Potsdamer Platz Bhf (Berlin)",
         "lines": [{"type": "line", "id": "u2", "name": "U2", "product": "subway"}, {"name": "M41", "product": "bus"}]}
        """
        let place = try JSONDecoder.transit.decode(Place.self, from: Data(json.utf8))
        XCTAssertEqual(place.lines?.map(\.name), ["U2", "M41"])
        let again = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(place))
        XCTAssertEqual(again.lines?.count, 2)
    }

    func testAStoredStopWithAnOldIdGivesWayToTheServersStop() {
        let spot = Coordinate(latitude: 52.4238, longitude: 13.3750)
        let stored = Place(kind: .stop, id: "old", name: "S Marienfelde", coordinate: spot)
        let current = Place(kind: .stop, id: "900073101", name: "S Marienfelde", coordinate: spot)
        let ranked = PlaceRanking.rank(query: "s marienfelde", remote: [current], known: [stored],
                                       usage: [PlaceRanking.usageKey(stored): 3])
        XCTAssertEqual(ranked.map(\.id), ["900073101"])
        // Without an answer from the server the stored one is all there is.
        XCTAssertEqual(PlaceRanking.rank(query: "s marienfelde", remote: [], known: [stored]).map(\.id), ["old"])
    }
}

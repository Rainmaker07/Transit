import XCTest
@testable import TransitKit

final class LegServiceTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let a = Place(kind: .stop, id: "1", name: "A")
    private let b = Place(kind: .stop, id: "2", name: "B")

    private func leg(cycle: Leg.Cycle? = nil, alternatives: [Departure]? = nil) -> Leg {
        var leg = Leg(origin: a, destination: b, departure: start, arrival: start.addingTimeInterval(600),
                      line: Line(name: "M41", product: .bus), direction: "Sonnenallee/Baumschulenstr.")
        leg.tripId = "own"
        leg.cycle = cycle
        leg.alternatives = alternatives
        return leg
    }

    private func departure(_ minutes: Double, line: String = "M41", direction: String = "Sonnenallee/Baumschulenstr.",
                           trip: String? = nil) -> Departure {
        Departure(tripId: trip ?? "t\(minutes)", when: start.addingTimeInterval(minutes * 60),
                  direction: direction, line: Line(name: line, product: .bus))
    }

    func testCycleFromTheJourney() {
        let service = LegService.of(leg(cycle: Leg.Cycle(min: 300, max: 600), alternatives: [departure(5)]))
        XCTAssertEqual(service.frequencyText, "every 5–10 min")
        XCTAssertEqual(service.next?.tripId, "t5.0")
    }

    func testSameGapsReadAsOneInterval() {
        let service = LegService.of(leg(cycle: Leg.Cycle(min: 600, max: 600)))
        XCTAssertEqual(service.frequencyText, "every 10 min")
        XCTAssertNil(service.next)
    }

    func testFrequencyAndNextFromTheBoard() {
        let board = [
            departure(0, trip: "own"),
            departure(-1, line: "M29"),
            departure(4, line: "M41", direction: "Hauptbahnhof"),
            departure(10), departure(20), departure(30),
        ]
        let service = LegService.of(leg(), departures: board)
        XCTAssertEqual(service.next?.tripId, "t10.0")
        XCTAssertEqual(service.frequencyText, "every 10 min")
    }

    func testDuplicatesFromBothSources() {
        let service = LegService.of(leg(alternatives: [departure(7)]), departures: [departure(7, trip: "other id"), departure(14)])
        XCTAssertEqual(service.next?.plannedWhen, start.addingTimeInterval(7 * 60))
        XCTAssertEqual(service.frequencyText, "every 7 min")
    }

    func testWalkHasNoService() {
        let walk = Leg(origin: a, destination: b, departure: start, walking: true)
        XCTAssertTrue(LegService.of(walk).isEmpty)
    }

    func testDirectionsMatchLoosely() {
        XCTAssertTrue(LegService.sameDirection("S Spandau (Berlin)", "S Spandau"))
        XCTAssertFalse(LegService.sameDirection("S Spandau", "S Erkner"))
        XCTAssertTrue(LegService.sameDirection(nil, "S Erkner"))
    }

    func testDecodesCycleAndAlternatives() throws {
        let json = """
        {"origin": {"type": "stop", "id": "1", "name": "A"}, "destination": {"type": "stop", "id": "2", "name": "B"},
         "plannedDeparture": "2026-12-12T10:00:00+01:00", "line": {"name": "U8", "product": "subway"},
         "tripId": "x", "cycle": {"min": 300, "max": 300, "nr": 12},
         "alternatives": [{"tripId": "y", "direction": "U Wittenau", "line": {"name": "U8", "product": "subway"},
                           "when": "2026-12-12T10:05:00+01:00", "plannedWhen": "2026-12-12T10:05:00+01:00"}]}
        """
        let leg = try JSONDecoder.transit.decode(Leg.self, from: Data(json.utf8))
        XCTAssertEqual(leg.cycle?.min, 300)
        XCTAssertEqual(leg.alternatives?.first?.tripId, "y")
        XCTAssertEqual(LegService.of(leg).frequencyText, "every 5 min")
    }
}

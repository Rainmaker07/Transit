import XCTest
@testable import TransitKit

/// The hand-made U9 platform at Rathaus Steglitz (scripts/exits/manual_exits.json), checked against
/// the changes that were described for it: the line ends here, so a train arrives with the buffer end
/// at its front and the far end, towards Schloßstraße, at its rear.
final class RathausSteglitzTests: XCTestCase {
    private func database() throws -> ExitDatabase {
        // This file sits in Packages/TransitKit/Tests/TransitKitTests.
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        let data = try Data(contentsOf: url.appendingPathComponent("scripts/exits/manual_exits.json"))
        return ExitDatabase(platforms: try JSONDecoder().decode([PlatformExitInfo].self, from: data))
    }

    private let station = Place(kind: .stop, id: "900062202", name: "S+U Rathaus Steglitz (Berlin)",
                                coordinate: Coordinate(latitude: 52.45604, longitude: 13.32157))
    private let schlossstrasse = Place(kind: .stop, id: "900062201", name: "U Schloßstraße (Berlin)",
                                       coordinate: Coordinate(latitude: 52.4620, longitude: 13.3260))

    private func advice(changingTo line: String, product: Product, at stop: Coordinate) throws -> LegBoardingAdvice {
        let arrival = Leg(origin: schlossstrasse, destination: station, line: Line(name: "U9", product: .subway),
                          stopovers: [Stopover(stop: schlossstrasse), Stopover(stop: station)])
        let origin = Place(kind: .stop, id: "x", name: "S+U Rathaus Steglitz (Berlin)", coordinate: stop)
        let next = Leg(origin: origin, destination: schlossstrasse, line: Line(name: line, product: product))
        return try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [arrival, next], database: database()))
    }

    private func check(_ advice: LegBoardingAdvice, _ prefix: String, _ section: TrainSection,
                       file: StaticString = #filePath, line: UInt = #line) {
        let chosen = advice.recommended
        XCTAssertTrue(chosen?.exit.id.hasPrefix(prefix) == true, "\(chosen?.exit.id ?? "none")", file: file, line: line)
        XCTAssertEqual(chosen?.section, section, file: file, line: line)
    }

    func testTheTrainRunsAwayFromSchlossstrasse() throws {
        let advice = try advice(changingTo: "M48", product: .bus, at: Coordinate(latitude: 52.457214, longitude: 13.321255))
        XCTAssertFalse(advice.travelsTowardsReference)
    }

    func testS1IsAtTheFront() throws {
        let advice = try advice(changingTo: "S1", product: .suburban, at: Coordinate(latitude: 52.4554, longitude: 13.3223))
        check(advice, "rs-buf-s1", .front)
    }

    func testBusesAtStopsThreeAndFourAreAtTheRear() throws {
        check(try advice(changingTo: "M48", product: .bus, at: Coordinate(latitude: 52.457214, longitude: 13.321255)), "rs-far-34", .back)
        check(try advice(changingTo: "282", product: .bus, at: Coordinate(latitude: 52.456767, longitude: 13.321613)), "rs-far-34", .back)
    }

    func testStopOneIsAtTheRearAndTheTerminalAtTheFront() throws {
        check(try advice(changingTo: "283", product: .bus, at: Coordinate(latitude: 52.45634, longitude: 13.319931)), "rs-far-12", .back)
        check(try advice(changingTo: "283", product: .bus, at: Coordinate(latitude: 52.455705, longitude: 13.320827)), "rs-buf-terminal", .front)
        check(try advice(changingTo: "M82", product: .bus, at: Coordinate(latitude: 52.455632, longitude: 13.321025)), "rs-buf-terminal", .front)
    }

    func testStopNineIsAtTheFront() throws {
        let advice = try advice(changingTo: "170", product: .bus, at: Coordinate(latitude: 52.45616, longitude: 13.322495))
        XCTAssertEqual(advice.recommended?.section, .front)
    }

    func testTheMiddleExitIsInTheMiddleOfTheTrain() throws {
        let advice = try advice(changingTo: "M48", product: .bus, at: Coordinate(latitude: 52.457214, longitude: 13.321255))
        XCTAssertEqual(advice.option(for: "rs-mid-stairs")?.section, .middle)
        XCTAssertEqual(advice.option(for: "rs-mid-escalator")?.section, .middle)
    }

    func testEveryExitIsOnThePlatform() throws {
        let platform = try XCTUnwrap(database().platforms.first)
        XCTAssertEqual(platform.lines, ["U9"])
        XCTAssertFalse(platform.verified)
        XCTAssertTrue(platform.exits.allSatisfy { (0...1).contains($0.position) })
        XCTAssertEqual(Set(platform.exits.map(\.kind)), [.stairs, .escalator, .elevator])
    }
}

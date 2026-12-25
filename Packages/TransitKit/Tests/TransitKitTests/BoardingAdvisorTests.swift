import XCTest
@testable import TransitKit

final class BoardingAdvisorTests: XCTestCase {
    private let hermannplatz = Place(kind: .stop, id: "900078101", name: "U Hermannplatz")
    private let rathausNeukoelln = Place(kind: .stop, id: "900078102", name: "U Rathaus Neukölln")
    private let suedstern = Place(kind: .stop, id: "900016202", name: "U Südstern")

    private var database: ExitDatabase {
        ExitDatabase(platforms: [
            PlatformExitInfo(
                id: "h-u7",
                stationId: "900078101",
                stationName: "U Hermannplatz",
                lines: ["U7"],
                towardsStopId: "900078102",
                towardsStopName: "Rathaus Neukölln",
                exits: [
                    PlatformExit(id: "west", name: "West", position: 0.1),
                    PlatformExit(id: "u8", name: "Transfer U8", position: 0.55, transfers: ["U8"]),
                    PlatformExit(id: "east", name: "East", position: 0.95),
                ]
            ),
        ])
    }

    private func u7Leg(from origin: Place) -> Leg {
        Leg(
            origin: origin,
            destination: hermannplatz,
            line: Line(name: "U7", product: .subway),
            stopovers: [Stopover(stop: origin), Stopover(stop: hermannplatz)]
        )
    }

    func testSectionThresholds() {
        XCTAssertEqual(TrainSection.at(0), .back)
        XCTAssertEqual(TrainSection.at(0.5), .middle)
        XCTAssertEqual(TrainSection.at(0.99), .front)
    }

    func testTrainRunningTowardsReference() throws {
        // Coming from Südstern, the train runs towards Rathaus Neukölln: position 1 is the front.
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [u7Leg(from: suedstern)], database: database))
        XCTAssertTrue(advice.travelsTowardsReference)
        XCTAssertEqual(advice.option(for: "east")?.section, .front)
        XCTAssertEqual(advice.option(for: "west")?.section, .back)
        XCTAssertEqual(advice.options.map(\.exit.id), ["east", "u8", "west"])
        XCTAssertNil(advice.recommended, "final leg: the user picks the exit")
    }

    func testTrainRunningAwayFromReference() throws {
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [u7Leg(from: rathausNeukoelln)], database: database))
        XCTAssertFalse(advice.travelsTowardsReference)
        XCTAssertEqual(advice.option(for: "east")?.section, .back)
        XCTAssertEqual(advice.option(for: "west")?.section, .front)
    }

    func testRecommendsTransferExit() throws {
        let walk = Leg(origin: hermannplatz, destination: hermannplatz, walking: true)
        let u8 = Leg(origin: hermannplatz, destination: suedstern, line: Line(name: "U8", product: .subway))
        let legs = [u7Leg(from: suedstern), walk, u8]

        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: legs, database: database))
        XCTAssertEqual(advice.recommended?.exit.id, "u8")
        XCTAssertEqual(advice.recommended?.section, .middle)
        XCTAssertEqual(advice.reason, .transfer(line: "U8"))
        XCTAssertNil(BoardingAdvisor.advice(forLegAt: 2, of: legs, database: database), "no data for Südstern")
    }

    // MARK: Escalators

    /// A U7 arriving at a platform with these exits, to change to the U8.
    private func escalators(_ exits: [PlatformExit]) throws -> LegBoardingAdvice {
        var platform = database.platforms[0]
        platform.exits = exits
        let u8 = Leg(origin: hermannplatz, destination: suedstern, line: Line(name: "U8", product: .subway))
        return try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [u7Leg(from: suedstern), u8],
                                                    database: ExitDatabase(platforms: [platform])))
    }

    func testAnEscalatorRunningTowardsThePlatformIsNotAdvised() throws {
        let advice = try escalators([
            PlatformExit(id: "down", name: "Escalator down only", position: 0.6, kind: .escalator, transfers: ["U8"],
                         escalator: .arriving, leavesBy: .up),
            PlatformExit(id: "up", name: "Escalator up", position: 0.5, kind: .escalator, transfers: ["U8"],
                         escalator: .leaving, leavesBy: .up),
        ])
        XCTAssertEqual(advice.recommended?.id, "up")
        XCTAssertNil(advice.escalatorNote)
        XCTAssertEqual(advice.option(for: "down")?.exit.escalatorDirection, .down)
    }

    func testStairsNextToADownEscalatorSayWhereTheNextOneUpIs() throws {
        let advice = try escalators([
            PlatformExit(id: "stairs", name: "Stairs, middle", position: 0.6, kind: .stairs, transfers: ["U8"],
                         escalator: .arriving, leavesBy: .up),
            PlatformExit(id: "up", name: "Escalator up, middle", position: 0.5, kind: .escalator,
                         escalator: .leaving, leavesBy: .up),
        ])
        XCTAssertEqual(advice.recommended?.id, "stairs")
        // A platform without measured ends counts as 140 m.
        XCTAssertEqual(advice.escalatorNote, "The escalator here only runs down. The nearest escalator up is about 15 m further back.")
    }

    func testExitDirectionsAreReadAndUnknownOnesIgnored() throws {
        let json = """
        [{"name": "A", "position": 0.5, "kind": "escalator", "escalator": "arriving", "leavesBy": "down"},
         {"name": "B", "position": 0.5, "kind": "escalator", "escalator": "sideways"}]
        """
        let exits = try JSONDecoder().decode([PlatformExit].self, from: Data(json.utf8))
        XCTAssertFalse(exits[0].isWayOff)
        XCTAssertEqual(exits[0].escalatorDirection, .up)
        XCTAssertTrue(exits[1].isWayOff)
        XCTAssertNil(exits[1].escalator)
    }

    func testNoAdviceWithoutDirection() {
        var leg = u7Leg(from: suedstern)
        leg.stopovers = nil
        XCTAssertNil(BoardingAdvisor.advice(forLegAt: 0, of: [leg], database: database))
    }

    func testNoAdviceForBuses() {
        var leg = u7Leg(from: suedstern)
        leg.line = Line(name: "U7", product: .bus)
        XCTAssertNil(BoardingAdvisor.advice(forLegAt: 0, of: [leg], database: database))
    }

    func testMatchesByNameWhenIdsDiffer() throws {
        let otherId = Place(kind: .stop, id: "de:11000:999999999", name: "U Hermannplatz (Berlin)")
        var leg = u7Leg(from: suedstern)
        leg.destination = otherId
        leg.stopovers = [Stopover(stop: suedstern), Stopover(stop: otherId)]
        XCTAssertNotNil(BoardingAdvisor.advice(forLegAt: 0, of: [leg], database: database))
    }

    func testNameNormalization() {
        XCTAssertTrue(NameMatch.same("S+U Alexanderplatz Bhf (Berlin)", "Alexanderplatz"))
        XCTAssertTrue(NameMatch.same("U Französische Str.", "Französische Straße"))
        XCTAssertFalse(NameMatch.same("U Hermannplatz", "U Hermannstraße"))
    }
}

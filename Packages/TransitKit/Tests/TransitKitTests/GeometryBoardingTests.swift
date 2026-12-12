import XCTest
@testable import TransitKit

/// Boarding advice from generated (OpenStreetMap) platform data: stops matched by distance,
/// direction worked out from coordinates.
final class GeometryBoardingTests: XCTestCase {
    // A north-south platform, about 120 m long.
    private let south = Coordinate(latitude: 52.5000, longitude: 13.4000)
    private let north = Coordinate(latitude: 52.5011, longitude: 13.4000)
    private let east = Coordinate(latitude: 52.5005, longitude: 13.4030)

    private lazy var station = Place(kind: .stop, id: "900000001", name: "U Alpha-Straße (Berlin)",
                                     coordinate: Coordinate(latitude: 52.5006, longitude: 13.4010))
    private lazy var fromNorth = Place(kind: .stop, id: "900000002", name: "U Beta",
                                       coordinate: Coordinate(latitude: 52.5100, longitude: 13.4000))
    private lazy var fromSouth = Place(kind: .stop, id: "900000003", name: "U Gamma",
                                       coordinate: Coordinate(latitude: 52.4900, longitude: 13.4000))

    private var database: ExitDatabase {
        ExitDatabase(platforms: [
            PlatformExitInfo(
                id: "osm-w1", stationId: "osm-r600", stationName: "U Alpha", lines: ["U8"],
                towardsStopId: nil, towardsStopName: "U Beta",
                exits: [
                    PlatformExit(id: "s", name: "Stairs, south end", position: 0.05, coordinate: south),
                    PlatformExit(id: "m", name: "Escalator, middle", position: 0.5, kind: .escalator,
                                 coordinate: Coordinate(latitude: 52.50055, longitude: 13.4000)),
                    PlatformExit(id: "n", name: "Lift, north end", position: 0.95, kind: .elevator, coordinate: north),
                ],
                ends: [south, north],
                center: Coordinate(latitude: 52.50055, longitude: 13.4000),
                platformRefs: ["1", "2"],
                source: "OpenStreetMap"
            ),
            PlatformExitInfo(
                id: "osm-w3", stationId: "osm-r600", stationName: "U Alpha", lines: ["U2"],
                towardsStopId: nil, towardsStopName: "",
                exits: [PlatformExit(id: "u2", name: "Stairs", position: 0.5, coordinate: east)],
                ends: [Coordinate(latitude: 52.5005, longitude: 13.4020), Coordinate(latitude: 52.5005, longitude: 13.4040)],
                center: east
            ),
        ])
    }

    private func leg(from origin: Place) -> Leg {
        Leg(origin: origin, destination: station, line: Line(name: "U8", product: .subway),
            stopovers: [Stopover(stop: origin), Stopover(stop: station)])
    }

    func testMatchesStopByDistance() {
        XCTAssertEqual(database.platforms(at: station, line: "U8").map(\.id), ["osm-w1"])
        let farAway = Place(kind: .stop, id: "x", name: "Elsewhere", coordinate: Coordinate(latitude: 52.52, longitude: 13.40))
        XCTAssertTrue(database.platforms(at: farAway, line: "U8").isEmpty)
    }

    func testDirectionFromCoordinates() throws {
        // Arriving from the north, the train runs south: the north lift is at the back.
        var advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [leg(from: fromNorth)], database: database))
        XCTAssertFalse(advice.travelsTowardsReference)
        XCTAssertEqual(advice.option(for: "n")?.section, .back)
        XCTAssertEqual(advice.option(for: "s")?.section, .front)

        advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [leg(from: fromSouth)], database: database))
        XCTAssertTrue(advice.travelsTowardsReference)
        XCTAssertEqual(advice.option(for: "n")?.section, .front)
    }

    func testTransferToNearestExitWithoutLabels() throws {
        let u2 = Leg(origin: station, destination: fromNorth, line: Line(name: "U2", product: .subway))
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [leg(from: fromSouth), u2], database: database))
        XCTAssertEqual(advice.recommended?.exit.id, "m")
        XCTAssertEqual(advice.reason, .transfer(line: "U2"))
    }

    func testRecommendsExitTowardsTheWalkThatFollows() throws {
        // Leaving on foot to a bus stop 1 km north: the north end is the way out.
        let busStop = Place(kind: .stop, id: "900000009", name: "Varian-Fry-Str.",
                            coordinate: Coordinate(latitude: 52.5100, longitude: 13.4010))
        let walk = Leg(origin: station, destination: busStop, walking: true)
        let bus = Leg(origin: busStop, destination: fromNorth, line: Line(name: "200", product: .bus))
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [leg(from: fromSouth), walk, bus], database: database))
        XCTAssertEqual(advice.recommended?.exit.id, "n")
        XCTAssertEqual(advice.reason, .towards(place: "Varian-Fry-Str."))
        XCTAssertEqual(advice.recommended?.section, .front)
    }

    func testWalkPathShowsTheWayOut() throws {
        // The destination lies north-east, but the footpath leaves the station southwards first.
        let destination = Place(kind: .location, id: "", name: "Tauentzienstraße 13",
                                coordinate: Coordinate(latitude: 52.5040, longitude: 13.4060))
        var walk = Leg(origin: station, destination: destination, walking: true)
        walk.polyline = [
            Coordinate(latitude: 52.5006, longitude: 13.4010),
            Coordinate(latitude: 52.4990, longitude: 13.4005),
            Coordinate(latitude: 52.4980, longitude: 13.4040),
            Coordinate(latitude: 52.5040, longitude: 13.4060),
        ]
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [leg(from: fromNorth), walk], database: database))
        XCTAssertEqual(advice.recommended?.exit.id, "s")
        XCTAssertEqual(advice.reason, .towards(place: "Tauentzienstraße 13"))
    }

    func testNoTargetWhenTheTripEndsAtTheStation() throws {
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [leg(from: fromSouth)], database: database))
        XCTAssertNil(advice.recommended)
    }

    func testPlatformNumbers() {
        let info = database.platforms[0]
        XCTAssertTrue(info.hasPlatformNumber("2"))
        XCTAssertFalse(info.hasPlatformNumber("5"))
        XCTAssertTrue(info.hasPlatformNumber(nil))
    }

    func testLoadsGeneratedDocument() throws {
        let json = """
        {"generatedAt": "2026-12-11T20:00:00Z", "attribution": "© OpenStreetMap contributors",
         "platforms": [{"id": "osm-w1", "stationId": "osm-r600", "stationName": "U Alpha", "lines": ["U8"],
           "towardsStopName": "", "ends": [{"latitude": 52.5, "longitude": 13.4}, {"latitude": 52.501, "longitude": 13.4}],
           "center": {"latitude": 52.5005, "longitude": 13.4}, "platformRefs": ["1"], "source": "OpenStreetMap",
           "exits": [{"id": "e", "name": "Stairs", "position": 0.2, "kind": "stairs",
                      "coordinate": {"latitude": 52.5002, "longitude": 13.4}, "source": "OpenStreetMap"}]}]}
        """
        let db = try ExitDatabase.load(from: Data(json.utf8))
        XCTAssertEqual(db.platforms.count, 1)
        XCTAssertEqual(db.attribution, "© OpenStreetMap contributors")
        XCTAssertNotNil(db.generatedAt)
        XCTAssertEqual(db.platforms[0].ends?.count, 2)
        XCTAssertEqual(db.platforms[0].towardsLabel, "the far end")
        XCTAssertNotNil(db.platforms[0].exits[0].coordinate)

        // The older plain-array format still loads.
        let array = try ExitDatabase.load(from: Data("[]".utf8))
        XCTAssertTrue(array.platforms.isEmpty)
    }
}

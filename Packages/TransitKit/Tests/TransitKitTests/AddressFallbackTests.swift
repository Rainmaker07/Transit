import XCTest
@testable import TransitKit

final class AddressFallbackTests: XCTestCase {
    func testExplainsNoStopNearAddress() {
        let error = BVGError.http(status: 500, message: "H9220: journeys search: no stations found close to the address")
        XCTAssertTrue(error.isNoStopNearAddress)
        XCTAssertEqual(error.errorDescription, "There's no stop within walking distance of this address. Pick a stop nearby instead.")
        XCTAssertFalse(BVGError.http(status: 500, message: "H890: journeys search unsuccessful").isNoStopNearAddress)
        XCTAssertEqual(BVGError.http(status: 500, message: "H890: journeys search unsuccessful").errorDescription,
                       "No connection found for this time. Try a later time or other options.")
        XCTAssertEqual(BVGError.http(status: 500, message: "Something else").errorDescription, "Something else")
    }

    func testAddsWalksToAndFromTheNearestStops() {
        let home = Place(kind: .location, id: "home", name: "Gartenweg 1")
        let work = Place(kind: .location, id: "work", name: "Am Feld 3")
        let a = Place(kind: .stop, id: "1", name: "U Rudow")
        let b = Place(kind: .stop, id: "2", name: "S Grünau")
        let departs = Date(timeIntervalSince1970: 1_800_000_000)
        let ride = Leg(origin: a, destination: b, departure: departs, arrival: departs.addingTimeInterval(1200),
                       line: Line(name: "X11", product: .bus))
        let journey = BVGClient.addingWalks(to: Journey(legs: [ride]), from: (home, a, 960), to: (b, work, 480), speed: .normal)
        XCTAssertEqual(journey.legs.count, 3)
        XCTAssertTrue(journey.legs[0].walking)
        XCTAssertEqual(journey.legs[0].origin.name, "Gartenweg 1")
        XCTAssertEqual(journey.legs[0].distance, 960)
        // 960 m at 4.8 km/h is 12 minutes.
        XCTAssertEqual(journey.departure!.timeIntervalSince(departs), -720, accuracy: 0.01)
        XCTAssertEqual(journey.arrival!.timeIntervalSince(departs), 1200 + 360, accuracy: 0.01)
        XCTAssertEqual(journey.legs.last?.destination.name, "Am Feld 3")
        XCTAssertEqual(journey.transfers, 0)
    }

    func testSamePlace() {
        let here = Coordinate(latitude: 52.5219, longitude: 13.4132)
        let a = Place(kind: .location, id: "current-location", name: "My location", coordinate: here)
        let alex = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz",
                         coordinate: Coordinate(latitude: 52.5216, longitude: 13.4122))
        let zoo = Place(kind: .stop, id: "900023201", name: "S+U Zoologischer Garten",
                        coordinate: Coordinate(latitude: 52.5066, longitude: 13.3326))
        XCTAssertTrue(BVGClient.isSamePlace(alex, alex))
        XCTAssertTrue(BVGClient.isSamePlace(a, alex))
        XCTAssertFalse(BVGClient.isSamePlace(alex, zoo))
        let blank = Place(kind: .location, id: "", name: "")
        XCTAssertFalse(BVGClient.isSamePlace(blank, blank))
        XCTAssertEqual(BVGError.sameStartAndDestination.errorDescription,
                       "Start and destination are the same place. Pick a different start or destination.")
    }

    func testExplainsUnknownStop() {
        let error = BVGError.http(status: 400, message: "LOCATION: location/stop not found")
        XCTAssertTrue(error.isUnknownStop)
        XCTAssertEqual(error.errorDescription, "The timetable doesn't know one of these stops. Pick it again from the search.")
        XCTAssertFalse(BVGError.http(status: 500, message: "H890: journeys search unsuccessful").isUnknownStop)
    }

    func testFindsAStopAgainUnderItsNewId() {
        let here = Coordinate(latitude: 52.4236, longitude: 13.3747)
        let old = Place(kind: .stop, id: "old", name: "S Marienfelde (Berlin)", coordinate: here)
        let new = Place(kind: .stop, id: "new", name: "S Marienfelde", coordinate: here)
        let other = Place(kind: .stop, id: "other", name: "Marienfelder Allee", coordinate: here)
        XCTAssertEqual(BVGClient.sameStop(as: old, in: [other, new])?.id, "new")
        XCTAssertNil(BVGClient.sameStop(as: old, in: [other]))
        // The same id is still known: nothing to replace.
        XCTAssertNil(BVGClient.sameStop(as: new, in: [new]))
        // A stop of the same name far away is another one.
        var far = new
        far.coordinate = Coordinate(latitude: 52.52, longitude: 13.41)
        XCTAssertNil(BVGClient.sameStop(as: old, in: [far]))
    }
}

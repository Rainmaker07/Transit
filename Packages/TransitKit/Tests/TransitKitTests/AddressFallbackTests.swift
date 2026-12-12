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
}

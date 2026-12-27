import XCTest
@testable import TransitKit

final class TripBreakTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func stop(_ name: String) -> Place { Place(kind: .stop, id: name, name: name) }

    private func ride(_ line: String, _ from: String, _ to: String, _ start: Double, _ end: Double) -> Leg {
        Leg(origin: stop(from), destination: stop(to), departure: now.addingTimeInterval(start * 60),
            arrival: now.addingTimeInterval(end * 60), line: Line(name: line), direction: to)
    }

    func testNothingBrokenNothingToDo() {
        let journey = Journey(legs: [ride("U7", "A", "B", 0, 10), ride("U8", "B", "C", 12, 20)])
        XCTAssertNil(TripBreak.of(journey, now: now))
    }

    func testMissedChangeStartsWhereAndWhenYouArrive() throws {
        let journey = Journey(legs: [ride("U7", "A", "B", -2, 9), ride("U8", "B", "C", 4, 16)])
        let broken = try XCTUnwrap(TripBreak.of(journey, now: now))
        XCTAssertEqual(broken.title, "You will miss the U8")
        XCTAssertEqual(broken.from.name, "B")
        XCTAssertEqual(broken.to.name, "C")
        XCTAssertEqual(broken.time, now.addingTimeInterval(9 * 60))
        XCTAssertEqual(broken.arrivingLine, "U7")

        let onward = Journey(legs: [ride("U8", "B", "C", 12, 24)])
        XCTAssertTrue(broken.offers(onward))
        XCTAssertFalse(broken.offers(Journey(legs: [ride("U8", "B", "C", 4, 16)])), "the ride that is missed")
        XCTAssertEqual(broken.ridden(journey, then: onward).legs.map { $0.line?.name }, ["U7", "U8"])
    }

    func testCancelledFirstRideStartsAtTheStart() throws {
        var first = ride("U7", "A", "B", 5, 10)
        first.cancelled = true
        let journey = Journey(legs: [first, ride("U8", "B", "C", 12, 20)])
        let broken = try XCTUnwrap(TripBreak.of(journey, now: now))
        XCTAssertEqual(broken.title, "The U7 is cancelled")
        XCTAssertEqual(broken.from.name, "A")
        XCTAssertEqual(broken.time, now)
        let onward = Journey(legs: [ride("M41", "A", "C", 6, 30)])
        XCTAssertEqual(broken.ridden(journey, then: onward).legs.count, 1)
    }

    func testAnArrivedTripIsLeftAlone() {
        var first = ride("U7", "A", "B", -60, -50)
        first.cancelled = true
        XCTAssertNil(TripBreak.of(Journey(legs: [first]), now: now))
    }
}

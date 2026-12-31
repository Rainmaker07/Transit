import XCTest
@testable import TransitKit

final class WalkDistanceTests: XCTestCase {
    private let station = Coordinate(latitude: 52.5096, longitude: 13.3759)
    private let stop = Coordinate(latitude: 52.5097, longitude: 13.3729)
    private let departs = Date(timeIntervalSince1970: 1_800_000_000)

    private func walk(_ metres: Int, minutes: Double, from: Coordinate?) -> Int? {
        Leg.believableWalk(metres, from: from, to: stop, departs: departs, arrives: departs.addingTimeInterval(minutes * 60))
    }

    func testADistanceNobodyCouldWalkInTimeIsReplaced() {
        let metres = walk(1030, minutes: 4, from: station)!
        XCTAssertEqual(Double(metres), 265, accuracy: 30)
        XCTAssertNil(walk(1030, minutes: 4, from: nil))
    }

    func testAWalkThatFitsTheTimeStays() {
        XCTAssertEqual(walk(300, minutes: 4, from: station), 300)
        XCTAssertEqual(walk(1030, minutes: 13, from: station), 1030)
    }
}

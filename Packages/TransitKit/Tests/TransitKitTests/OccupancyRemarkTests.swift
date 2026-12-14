import XCTest
@testable import TransitKit

final class OccupancyRemarkTests: XCTestCase {
    func testReadsOccupancyFromRemarks() {
        XCTAssertEqual(Occupancy(remark: Remark(type: "hint", text: "high occupancy expected")), .high)
        XCTAssertEqual(Occupancy(remark: Remark(type: "hint", summary: "Very high occupancy expected")), .veryHigh)
        XCTAssertEqual(Occupancy(remark: Remark(type: "hint", text: "low occupancy expected")), .low)
        XCTAssertEqual(Occupancy(remark: Remark(type: "hint", text: "exceptionally high occupancy expected")), .full)
        XCTAssertNil(Occupancy(remark: Remark(type: "hint", text: "Journey suggestion according to current traffic situation.")))
    }

    func testLegUsesTheRemarkWithoutLoadFactor() {
        let a = Place(kind: .stop, id: "1", name: "A")
        let b = Place(kind: .stop, id: "2", name: "B")
        var leg = Leg(origin: a, destination: b, line: Line(name: "U6", product: .subway))
        XCTAssertNil(leg.occupancy)
        leg.remarks = [Remark(type: "hint", text: "high occupancy expected")]
        XCTAssertEqual(leg.occupancy, .high)
    }
}

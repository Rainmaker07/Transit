import XCTest
@testable import TransitKit

final class NearestStopTests: XCTestCase {
    private func stop(_ id: String, _ distance: Int, train: Bool) -> Place {
        var place = Place(kind: .stop, id: id, name: id)
        place.distance = distance
        var products = Products()
        products.bus = !train
        products.subway = train
        place.products = products
        return place
    }

    func testAStationWithinReachBeatsACloserBusStop() {
        let found = NearestStop.choose(from: [stop("bus", 80, train: false), stop("u", 500, train: true)])
        XCTAssertEqual(found?.id, "u")
    }

    func testTheBusStopWhenTheStationIsFar() {
        let found = NearestStop.choose(from: [stop("u", 900, train: true), stop("bus", 80, train: false)])
        XCTAssertEqual(found?.id, "bus")
        XCTAssertNil(NearestStop.choose(from: []))
    }
}

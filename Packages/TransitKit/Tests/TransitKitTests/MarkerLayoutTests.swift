import XCTest
@testable import TransitKit

final class MarkerLayoutTests: XCTestCase {
    private func assertPlaces(_ got: [Double], _ expected: [Double], line: UInt = #line) {
        XCTAssertEqual(got.count, expected.count, line: line)
        for (a, b) in zip(got, expected) { XCTAssertEqual(a, b, accuracy: 0.001, line: line) }
    }

    func testMarkersApartStayPut() {
        assertPlaces(MarkerLayout.spread([20, 100, 60], gap: 18, within: 8...200), [20, 100, 60])
        assertPlaces(MarkerLayout.spread([], gap: 18, within: 8...200), [])
    }

    func testMarkersOnOneSpotStandSideBySide() {
        assertPlaces(MarkerLayout.spread([100, 100], gap: 18, within: 8...200), [91, 109])
    }

    func testStaysInsideAtTheEnds() {
        // Stairs and lift both at the very front.
        assertPlaces(MarkerLayout.spread([0, 300, 300], gap: 18, within: 8...292), [8, 274, 292])
        assertPlaces(MarkerLayout.spread([0, 2], gap: 18, within: 8...292), [8, 26])
    }

    func testAMovedMarkerDoesNotLandOnTheNext() {
        assertPlaces(MarkerLayout.spread([100, 100, 115], gap: 18, within: 0...300), [87, 105, 123])
    }

    func testMoreThanFitAreSpacedEvenly() {
        assertPlaces(MarkerLayout.spread([5, 5, 5], gap: 18, within: 0...20), [0, 10, 20])
    }
}

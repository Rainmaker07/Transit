import XCTest
@testable import TransitKit

final class ShortNameTests: XCTestCase {
    func testAnAddressKeepsItsFirstPart() {
        XCTAssertEqual(ShortName.destination("Dussmann das KulturKaufhaus, Friedrichstraße 90, 10117 Berlin-Mitte"),
                       "Dussmann das KulturKaufhaus")
        XCTAssertEqual(ShortName.destination("Alexanderplatz, 10178 Berlin-Mitte"), "Alexanderplatz")
    }

    func testADirectionLosesItsVia() {
        XCTAssertEqual(ShortName.direction("U Breitenbachplatz via S Südkreuz"), "U Breitenbachplatz")
        XCTAssertEqual(ShortName.direction("Falkenberg"), "Falkenberg")
    }

    func testAStopKeepsItsName() {
        XCTAssertEqual(ShortName.destination("Mitte, Memhardstr."), "Mitte, Memhardstr.")
    }
}

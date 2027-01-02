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

    func testTheCityIsLeftOut() {
        XCTAssertEqual(ShortName.withoutCity("S+U Potsdamer Platz Bhf (Berlin)"), "S+U Potsdamer Platz Bhf")
        XCTAssertEqual(ShortName.withoutCity("Tauentzienstraße 13, Berlin-Charlottenburg"), "Tauentzienstraße 13, Charlottenburg")
        XCTAssertEqual(ShortName.withoutCity("10785 Berlin-Tiergarten, Potsdamer Str. 1"), "10785 Tiergarten, Potsdamer Str. 1")
        XCTAssertEqual(ShortName.withoutCity("Alexanderplatz 1, Berlin"), "Alexanderplatz 1")
        XCTAssertEqual(ShortName.withoutCity("S+U Berlin Hauptbahnhof"), "S+U Berlin Hauptbahnhof")
    }
}

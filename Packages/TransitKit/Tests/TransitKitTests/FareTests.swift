import XCTest
@testable import TransitKit

final class FareTests: XCTestCase {
    private func stop(_ name: String, _ lat: Double, _ lon: Double) -> Place {
        Place(kind: .stop, id: name, name: name, coordinate: Coordinate(latitude: lat, longitude: lon))
    }

    private lazy var alexanderplatz = stop("Alexanderplatz", 52.5219, 13.4132)
    private lazy var spandau = stop("Spandau", 52.5345, 13.1975)
    private lazy var potsdam = stop("Potsdam Hbf", 52.3917, 13.0670)
    private lazy var wannsee = stop("Wannsee", 52.4213, 13.1793)

    private func journey(_ from: Place, _ to: Place, product: Product = .suburban, tickets: [Ticket]? = nil) -> Journey {
        var journey = Journey(legs: [Leg(origin: from, destination: to, line: Line(name: "S7", product: product))])
        journey.tickets = tickets
        return journey
    }

    func testZones() {
        XCTAssertEqual(FareZones.zone(of: alexanderplatz.coordinate!), "A")
        XCTAssertEqual(FareZones.zone(of: spandau.coordinate!), "B")
        XCTAssertEqual(FareZones.zone(of: potsdam.coordinate!), "C")
        XCTAssertEqual(FareZones.coverage(of: journey(alexanderplatz, spandau)), "AB")
        XCTAssertEqual(FareZones.coverage(of: journey(wannsee, potsdam)), "BC")
        XCTAssertEqual(FareZones.coverage(of: journey(alexanderplatz, potsdam)), "ABC")
    }

    func testTicketsFromTheTimetableWin() throws {
        let json = """
        {"legs":[],"tickets":[
          {"name":"Berlin Tarifgebiet A-B: Einzelfahrausweis – Regeltarif","price":3.8,"tariff":"Berlin","coverage":"AB","variant":"adult"},
          {"name":"Berlin Tarifgebiet A-B: Einzelfahrausweis – Ermäßigungstarif","price":2.4,"tariff":"Berlin","coverage":"AB","variant":"reduced"},
          {"name":"Berlin Tarifgebiet A-B: 24-Stunden-Karte","price":10.6,"coverage":"AB","variant":"adult"}
        ]}
        """
        let decoded = try JSONDecoder().decode(Journey.self, from: Data(json.utf8))
        let advice = FareAdvice.of(decoded)
        XCTAssertEqual(advice.zones, "AB")
        XCTAssertEqual(advice.ticket?.price, 3.8)
        XCTAssertFalse(advice.estimated)
        XCTAssertEqual(advice.summary(hasDeutschlandticket: false), "Berlin AB · €3.80")
    }

    func testEstimatedZonesAndDeutschlandticket() {
        let local = FareAdvice.of(journey(alexanderplatz, potsdam))
        XCTAssertTrue(local.estimated)
        XCTAssertEqual(local.summary(hasDeutschlandticket: false), "Berlin ABC")
        XCTAssertEqual(local.summary(hasDeutschlandticket: true), "Covered by your Deutschlandticket")
        let ice = FareAdvice.of(journey(alexanderplatz, potsdam, product: .express))
        XCTAssertFalse(ice.deutschlandticketValid)
        XCTAssertEqual(ice.summary(hasDeutschlandticket: true), "Needs a long-distance ticket on top of your Deutschlandticket")
    }

    func testShortTrip() {
        let tickets = [Ticket(name: "Kurzstrecke", price: 2.6, coverage: "AB"), Ticket(name: "Einzelfahrausweis AB", price: 3.8, coverage: "AB")]
        let advice = FareAdvice.of(journey(alexanderplatz, alexanderplatz, tickets: tickets))
        XCTAssertEqual(advice.summary(hasDeutschlandticket: false), "Short trip (Kurzstrecke) · €2.60")
    }
}

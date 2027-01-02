import XCTest
@testable import TransitKit

final class DecodingTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testDecodesRefreshedJourney() throws {
        // /journeys/:ref answers {"journey": {...}} with the same journey shape.
        let list = try JSONSerialization.jsonObject(with: fixture("journeys")) as? [String: Any]
        let first = try XCTUnwrap((list?["journeys"] as? [Any])?.first)
        let data = try JSONSerialization.data(withJSONObject: ["journey": first])
        let response = try JSONDecoder.transit.decode(JourneyResponse.self, from: data)
        XCTAssertEqual(response.journey.legs.count, 3)
    }

    func testDecodesJourneys() throws {
        let response = try JSONDecoder.transit.decode(JourneysResponse.self, from: fixture("journeys"))
        XCTAssertEqual(response.journeys.count, 1)
        XCTAssertNotNil(response.laterRef)

        let journey = try XCTUnwrap(response.journeys.first)
        XCTAssertEqual(journey.legs.count, 3)
        XCTAssertEqual(journey.transfers, 1)
        XCTAssertEqual(journey.duration, 12 * 60)

        let first = journey.legs[0]
        XCTAssertEqual(first.line?.name, "U7")
        XCTAssertEqual(first.line?.product, .subway)
        XCTAssertEqual(first.arrivalDelay, 60)
        XCTAssertEqual(first.stopovers?.count, 2)
        XCTAssertEqual(first.polyline?.first, Coordinate(latitude: 52.481, longitude: 13.435))
        XCTAssertEqual(first.origin.coordinate, Coordinate(latitude: 52.481, longitude: 13.435))
        XCTAssertEqual(first.origin.products?.subway, true)

        XCTAssertTrue(journey.legs[1].walking)
        XCTAssertFalse(journey.legs[1].isTransit)

        let address = journey.legs[2].destination
        XCTAssertEqual(address.kind, .location)
        XCTAssertEqual(address.name, "Oranienstraße 1")
        XCTAssertEqual(address.coordinate, Coordinate(latitude: 52.501, longitude: 13.418))
        XCTAssertNotNil(journey.legs[2].arrival, "fractional seconds should parse")
    }

    func testDecodesDeparturesInBothShapes() throws {
        let item = """
        { "tripId": "1|2|3", "when": "2026-12-11T08:00:00+01:00", "plannedWhen": "2026-12-11T07:59:00+01:00",
          "delay": 60, "platform": "2", "plannedPlatform": "1", "direction": "Wittenau",
          "line": { "name": "U8", "product": "subway" } }
        """
        let wrapped = try JSONDecoder.transit.decode(DeparturesResponse.self, from: Data("{\"departures\":[\(item)]}".utf8))
        let bare = try JSONDecoder.transit.decode(DeparturesResponse.self, from: Data("[\(item)]".utf8))
        XCTAssertEqual(wrapped.departures, bare.departures)
        XCTAssertTrue(wrapped.departures[0].platformChanged)
    }

    func testPlaceRoundTrip() throws {
        let place = Place(kind: .location, id: "x", name: "Home", address: "Home", coordinate: .init(latitude: 52.5, longitude: 13.4))
        let decoded = try JSONDecoder().decode(Place.self, from: JSONEncoder().encode(place))
        XCTAssertEqual(decoded, place)
    }

    func testJourneyQueryItems() {
        let stop = Place(kind: .stop, id: "900100003", name: "Alexanderplatz")
        XCTAssertEqual(stop.journeyQueryItems(prefix: "from"), [URLQueryItem(name: "from", value: "900100003")])

        let address = Place(kind: .location, id: "a", name: "Oranienstraße 1", address: "Oranienstraße 1",
                            coordinate: .init(latitude: 52.5, longitude: 13.4))
        let names = address.journeyQueryItems(prefix: "to").map(\.name)
        XCTAssertEqual(names, ["to.latitude", "to.longitude", "to.address"])
    }

    func testDropsBerlinSuffix() throws {
        let json = #"{"type":"stop","id":"900100003","name":"S+U Alexanderplatz Bhf (Berlin)"}"#
        let place = try JSONDecoder().decode(Place.self, from: Data(json.utf8))
        XCTAssertEqual(place.name, "S+U Alexanderplatz Bhf")
        XCTAssertEqual(ShortName.withoutCity("S+U Alexanderpl./Grunerstr.(Bln) [Grunerstr.]"),
                       "S+U Alexanderpl./Grunerstr. [Grunerstr.]")
    }

    func testStopIDNormalization() {
        XCTAssertEqual(StopID.normalize("de:11000:900100003::2"), "900100003")
        XCTAssertTrue(StopID.same("900100003", "de:11000:900100003"))
        XCTAssertEqual(BVGClient.pathComponent("1|2|3"), "1%7C2%7C3")
    }
}

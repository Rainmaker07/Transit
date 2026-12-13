import XCTest
@testable import TransitKit

final class LiftStatusTests: XCTestCase {
    private let json = """
    [{"equipmentnumber":10466015,"type":"ELEVATOR","description":"zu Gleis 1/2","geocoordX":13.41180,"geocoordY":52.52160,
      "state":"INACTIVE","stateExplanation":"under maintenance","stationnumber":4859},
     {"equipmentnumber":10466016,"type":"ESCALATOR","geocoordX":13.41300,"geocoordY":52.52200,"state":"ACTIVE"},
     {"equipmentnumber":10466017,"type":"ELEVATOR","geocoordX":13.42000,"geocoordY":52.52500,"state":"INACTIVE"}]
    """

    private func facilities() throws -> [Facility] {
        try JSONDecoder().decode([Facility].self, from: Data(json.utf8))
    }

    func testDecodes() throws {
        let list = try facilities()
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0].kind, .elevator)
        XCTAssertEqual(list[0].state, .inactive)
        XCTAssertEqual(list[0].coordinate?.latitude, 52.5216)
        XCTAssertEqual(list[0].headline, "Lift out of order (under maintenance)")
        XCTAssertEqual(list[1].kind, .escalator)
        XCTAssertFalse(list[1].isOutOfOrder)
    }

    func testMatchesByNumberThenByDistance() throws {
        let list = try facilities()
        // Exit data built with Deutsche Bahn's number.
        let numbered = PlatformExit(id: "osm-w1-db10466017", name: "Lift", position: 0.5, kind: .elevator)
        XCTAssertEqual(LiftStatus.outage(for: numbered, in: list)?.equipmentNumber, 10466017)
        // An OpenStreetMap lift 10 m from the broken one.
        let nearby = PlatformExit(id: "osm-n5", name: "Lift", position: 0.9, kind: .elevator,
                                  coordinate: Coordinate(latitude: 52.52169, longitude: 13.41180))
        XCTAssertEqual(LiftStatus.outage(for: nearby, in: list)?.equipmentNumber, 10466015)
        // The escalator nearby works.
        let escalator = PlatformExit(id: "osm-w9", name: "Escalator", position: 0.2, kind: .escalator,
                                     coordinate: Coordinate(latitude: 52.52200, longitude: 13.41300))
        XCTAssertNotNil(LiftStatus.match(escalator, in: list))
        XCTAssertNil(LiftStatus.outage(for: escalator, in: list))
        // Stairs never have a status; a lift far away doesn't match.
        XCTAssertNil(LiftStatus.outage(for: PlatformExit(name: "Stairs", position: 0.1, coordinate: nearby.coordinate), in: list))
        let far = PlatformExit(id: "osm-n6", name: "Lift", position: 0.1, kind: .elevator,
                               coordinate: Coordinate(latitude: 52.53, longitude: 13.40))
        XCTAssertNil(LiftStatus.outage(for: far, in: list))
    }

    func testArea() {
        let area = FaStaClient.area(around: Coordinate(latitude: 52.5, longitude: 13.4), radius: 250)
        let parts = area.split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 4)
        XCTAssertLessThan(parts[0], 13.4)
        XCTAssertLessThan(parts[1], 52.5)
        XCTAssertGreaterThan(parts[2], 13.4)
        XCTAssertGreaterThan(parts[3], 52.5)
    }

    func testCredentialsTrimmed() {
        let keys = DBCredentials(clientId: " abc \n", apiKey: "")
        XCTAssertEqual(keys.clientId, "abc")
        XCTAssertFalse(keys.isComplete)
    }
}

final class AccessibilityCloudTests: XCTestCase {
    private let json = """
    {"type":"FeatureCollection","featureCount":4,"features":[
     {"type":"Feature","geometry":{"type":"Point","coordinates":[13.4118,52.5216]},
      "properties":{"category":"elevator","originalId":"10466015","isWorking":false}},
     {"type":"Feature","geometry":{"type":"Point","coordinates":[13.4130,52.5220]},
      "properties":{"category":"escalator","isWorking":true}},
     {"type":"Feature","geometry":{"type":"Point","coordinates":[13.4140,52.5230]},
      "properties":{"category":"escalator"}},
     {"type":"Feature","geometry":{"type":"Point","coordinates":[13.4150,52.5240]},
      "properties":{"category":"toilets","isWorking":true}}]}
    """

    func testParsesLiftsAndEscalators() {
        let list = AccessibilityCloudClient.parse(Data(json.utf8))
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0].kind, .elevator)
        XCTAssertTrue(list[0].isOutOfOrder)
        XCTAssertEqual(list[0].coordinate?.latitude, 52.5216)
        XCTAssertEqual(list[0].coordinate?.longitude, 13.4118)
        XCTAssertEqual(list[1].kind, .escalator)
        XCTAssertFalse(list[1].isOutOfOrder)
        XCTAssertEqual(list[2].state, .unknown)
        XCTAssertEqual(list[0].source, .accessibilityCloud)
    }

    func testBadAnswerIsEmpty() {
        XCTAssertTrue(AccessibilityCloudClient.parse(Data("nope".utf8)).isEmpty)
    }

    func testMergeDropsDuplicates() {
        let db = [Facility(equipmentNumber: 1, kind: .elevator, coordinate: Coordinate(latitude: 52.5216, longitude: 13.4118), state: .inactive)]
        let extra = AccessibilityCloudClient.parse(Data(json.utf8))
        let merged = AccessibilityCloudClient.merge(db, extra)
        XCTAssertEqual(merged.count, 3)   // the lift is in both; the two escalators are new
        XCTAssertEqual(merged.filter { $0.kind == .elevator }.count, 1)
        XCTAssertEqual(merged.first?.source, .deutscheBahn)
    }

    func testTokenTrimmed() {
        XCTAssertEqual(AccessibilityCloudClient(token: " abc\n").token, "abc")
        XCTAssertFalse(AccessibilityCloudClient(token: "  ").isComplete)
    }
}

final class BerlinLiftsTests: XCTestCase {
    func testStationNameFromRelatedPlace() {
        let json = """
        {"type":"FeatureCollection","features":[
          {"geometry":{"coordinates":[13.4118,52.5216]},
           "properties":{"category":"elevator","isWorking":false,"placeInfoId":"p1"}},
          {"geometry":{"coordinates":[13.42,52.53]},
           "properties":{"category":"escalator","isWorking":true,"placeInfoId":"missing"}}],
         "related":{"placeInfos":{"p1":{"properties":{"name":"U Alexanderplatz"}}}}}
        """
        let list = AccessibilityCloudClient.parse(Data(json.utf8))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].stationName, "U Alexanderplatz")
        XCTAssertNil(list[1].stationName)
    }

    func testCirclesCoverBerlinAndOverlapDedupes() {
        XCTAssertGreaterThanOrEqual(AccessibilityCloudClient.berlinCentres.count, 5)
        let lift = Facility(kind: .elevator, coordinate: Coordinate(latitude: 52.55, longitude: 13.4), state: .inactive)
        let again = Facility(kind: .elevator, coordinate: Coordinate(latitude: 52.55001, longitude: 13.4), state: .inactive)
        XCTAssertEqual(AccessibilityCloudClient.merge([lift], [again], radius: 5).count, 1)
    }
}

final class AccessibilityCloudPagingTests: XCTestCase {
    func testPageCountsEveryEntryAndTheTotal() {
        let json = """
        {"type":"FeatureCollection","featureCount":3,"totalFeatureCount":2500,"features":[
          {"geometry":{"coordinates":[13.41,52.52]},"properties":{"category":"elevator","isWorking":true}},
          {"geometry":{"coordinates":[13.42,52.53]},"properties":{"category":"vending-machine"}},
          {"geometry":{"coordinates":[13.43,52.54]},"properties":{"category":"escalator","isWorking":false}}]}
        """
        let page = AccessibilityCloudClient.parsePage(Data(json.utf8))
        XCTAssertEqual(page.entries, 3, "other kinds of equipment still use up the page")
        XCTAssertEqual(page.total, 2500)
        XCTAssertEqual(page.facilities.count, 2)
        XCTAssertEqual(page.facilities.last?.kind, .escalator)
        XCTAssertTrue(page.facilities.last?.isOutOfOrder ?? false)
    }
}

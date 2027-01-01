import XCTest
@testable import TransitKit

final class AddressFallbackTests: XCTestCase {
    func testExplainsNoStopNearAddress() {
        let error = BVGError.http(status: 500, message: "H9220: journeys search: no stations found close to the address")
        XCTAssertTrue(error.isNoStopNearAddress)
        XCTAssertEqual(error.errorDescription, "There's no stop within walking distance of this address. Pick a stop nearby instead.")
        XCTAssertFalse(BVGError.http(status: 500, message: "H890: journeys search unsuccessful").isNoStopNearAddress)
        XCTAssertEqual(BVGError.http(status: 500, message: "H890: journeys search unsuccessful").errorDescription,
                       "No connection found for this time. Try a later time or other options.")
        XCTAssertEqual(BVGError.http(status: 500, message: "Something else").errorDescription, "Something else")
    }

    func testAddsWalksToAndFromTheNearestStops() {
        let home = Place(kind: .location, id: "home", name: "Gartenweg 1")
        let work = Place(kind: .location, id: "work", name: "Am Feld 3")
        let a = Place(kind: .stop, id: "1", name: "U Rudow")
        let b = Place(kind: .stop, id: "2", name: "S Grünau")
        let departs = Date(timeIntervalSince1970: 1_800_000_000)
        let ride = Leg(origin: a, destination: b, departure: departs, arrival: departs.addingTimeInterval(1200),
                       line: Line(name: "X11", product: .bus))
        let journey = BVGClient.addingWalks(to: Journey(legs: [ride]), from: (home, a, 960), to: (b, work, 480), speed: .normal)
        XCTAssertEqual(journey.legs.count, 3)
        XCTAssertTrue(journey.legs[0].walking)
        XCTAssertEqual(journey.legs[0].origin.name, "Gartenweg 1")
        XCTAssertEqual(journey.legs[0].distance, 960)
        // 960 m at 4.8 km/h is 12 minutes.
        XCTAssertEqual(journey.departure!.timeIntervalSince(departs), -720, accuracy: 0.01)
        XCTAssertEqual(journey.arrival!.timeIntervalSince(departs), 1200 + 360, accuracy: 0.01)
        XCTAssertEqual(journey.legs.last?.destination.name, "Am Feld 3")
        XCTAssertEqual(journey.transfers, 0)
    }

    func testLeavesTimeForTheWalkToTheStop() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FarAddressService.self]
        let client = BVGClient(baseURL: URL(string: "https://far.test")!, session: URLSession(configuration: configuration))
        let from = Place(kind: .location, id: "", name: "Gartenweg 1",
                         coordinate: Coordinate(latitude: 52.4236, longitude: 13.3747))
        let to = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz")
        // 960 m at 4.8 km/h is 12 minutes, so the ride is asked for from 12 minutes later.
        let response = try await client.journeys(from: from, to: to,
                                                 time: .departure(Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertTrue(response.journeys.isEmpty)
    }

    func testSamePlace() {
        let here = Coordinate(latitude: 52.5219, longitude: 13.4132)
        let a = Place(kind: .location, id: "current-location", name: "My location", coordinate: here)
        let alex = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz",
                         coordinate: Coordinate(latitude: 52.5216, longitude: 13.4122))
        let zoo = Place(kind: .stop, id: "900023201", name: "S+U Zoologischer Garten",
                        coordinate: Coordinate(latitude: 52.5066, longitude: 13.3326))
        XCTAssertTrue(BVGClient.isSamePlace(alex, alex))
        XCTAssertTrue(BVGClient.isSamePlace(a, alex))
        XCTAssertFalse(BVGClient.isSamePlace(alex, zoo))
        let blank = Place(kind: .location, id: "", name: "")
        XCTAssertFalse(BVGClient.isSamePlace(blank, blank))
        XCTAssertEqual(BVGError.sameStartAndDestination.errorDescription,
                       "Start and destination are the same place. Pick a different start or destination.")
    }

    func testExplainsUnknownStop() {
        let error = BVGError.http(status: 400, message: "LOCATION: location/stop not found")
        XCTAssertTrue(error.isUnknownStop)
        XCTAssertEqual(error.errorDescription, "The timetable doesn't know one of these stops. Pick it again from the search.")
        XCTAssertFalse(BVGError.http(status: 500, message: "H890: journeys search unsuccessful").isUnknownStop)
    }

    func testSearchesByPositionWhenAStopIdStaysUnknown() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnknownStopService.self]
        let client = BVGClient(baseURL: URL(string: "https://timetable.test")!, session: URLSession(configuration: configuration))
        let from = Place(kind: .stop, id: "old", name: "S Marienfelde",
                         coordinate: Coordinate(latitude: 52.4236, longitude: 13.3747))
        let to = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz",
                       coordinate: Coordinate(latitude: 52.5216, longitude: 13.4122))
        // Answers only once the start is asked by position, with the destination still by id.
        let response = try await client.journeys(from: from, to: to)
        XCTAssertTrue(response.journeys.isEmpty)
    }

    func testSameRides() {
        let a = Place(kind: .stop, id: "1", name: "A"), b = Place(kind: .stop, id: "2", name: "B")
        let departs = Date(timeIntervalSince1970: 1_800_000_000)
        func journey(_ line: String, _ at: Date) -> Journey {
            var leg = Leg(origin: a, destination: b, departure: at, arrival: at.addingTimeInterval(600),
                          line: Line(name: line, product: .suburban))
            leg.plannedDeparture = at
            return Journey(legs: [leg])
        }
        XCTAssertTrue(BVGClient.haveSameRides(journey("S2", departs), journey("S2", departs)))
        XCTAssertFalse(BVGClient.haveSameRides(journey("S2", departs), journey("S25", departs)))
        XCTAssertFalse(BVGClient.haveSameRides(journey("S2", departs), journey("S2", departs.addingTimeInterval(600))))
    }

    func testFindsAStopAgainUnderItsNewId() {
        let here = Coordinate(latitude: 52.4236, longitude: 13.3747)
        let old = Place(kind: .stop, id: "old", name: "S Marienfelde (Berlin)", coordinate: here)
        let new = Place(kind: .stop, id: "new", name: "S Marienfelde", coordinate: here)
        let other = Place(kind: .stop, id: "other", name: "Marienfelder Allee", coordinate: here)
        XCTAssertEqual(BVGClient.sameStop(as: old, in: [other, new])?.id, "new")
        XCTAssertNil(BVGClient.sameStop(as: old, in: [other]))
        // The same id is still known: nothing to replace.
        XCTAssertNil(BVGClient.sameStop(as: new, in: [new]))
        // A stop of the same name far away is another one.
        var far = new
        far.coordinate = Coordinate(latitude: 52.52, longitude: 13.41)
        XCTAssertNil(BVGClient.sameStop(as: old, in: [far]))
    }
}

/// A timetable that finds no stop near the address, and answers only for the right time from the nearest one.
private final class FarAddressService: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let query = url.query ?? ""
        let status: Int
        let body: String
        if url.path == "/locations/nearby" {
            (status, body) = (200, #"[{"type":"stop","id":"900000001","name":"Far Stop","distance":960}]"#)
        } else if query.contains("from=900000001") && query.contains("departure=1800000720") {
            (status, body) = (200, #"{"journeys":[]}"#)
        } else {
            (status, body) = (500, #"{"message":"H9220: journeys search: no stations found close to the address"}"#)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

/// A timetable that doesn't know the stop "old", and finds no stop by name.
private final class UnknownStopService: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let query = url.query ?? ""
        let status: Int
        let body: String
        if url.path == "/locations" {
            (status, body) = (200, "[]")
        } else if query.contains("from.latitude=") && query.contains("to=900100003") {
            (status, body) = (200, #"{"journeys":[]}"#)
        } else {
            (status, body) = (400, #"{"message":"LOCATION: location/stop not found"}"#)
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

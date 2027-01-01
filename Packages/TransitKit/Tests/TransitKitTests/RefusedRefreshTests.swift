import XCTest
@testable import TransitKit

final class RefusedRefreshTests: XCTestCase {
    func testReadsTheRunsWhenNeitherTheTokenNorTheSearchHelps() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingService.self]
        let client = BVGClient(baseURL: URL(string: "https://refusing.test")!, session: URLSession(configuration: configuration))
        let a = Place(kind: .stop, id: "900000001", name: "A"), b = Place(kind: .stop, id: "900000002", name: "B")
        let departs = Date(timeIntervalSince1970: 1_800_000_000)
        var leg = Leg(origin: a, destination: b, departure: departs, arrival: departs.addingTimeInterval(600),
                      line: Line(name: "S2", product: .suburban))
        leg.tripId = "run1"
        let fresh = try await client.refreshJourney(token: "token", known: Journey(legs: [leg]))
        XCTAssertEqual(fresh.legs.first?.departureDelay, 120)
        XCTAssertEqual(fresh.legs.first?.departure, departs.addingTimeInterval(120))
        XCTAssertEqual(fresh.refreshToken, "token")
    }
}

/// Refuses the token, finds nothing in a search, and knows the run.
private final class RefusingService: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let status: Int
        let body: String
        if url.path == "/journeys" {
            (status, body) = (200, #"{"journeys":[]}"#)
        } else if url.path == "/trips/run1" {
            (status, body) = (200, """
            {"trip":{"id":"run1","origin":{"type":"stop","id":"900000001","name":"A"},
            "destination":{"type":"stop","id":"900000002","name":"B"},"stopovers":[
            {"stop":{"type":"stop","id":"900000001","name":"A"},"plannedDeparture":"2027-01-15T08:00:00Z",
             "departure":"2027-01-15T08:02:00Z","departureDelay":120},
            {"stop":{"type":"stop","id":"900000002","name":"B"},"plannedArrival":"2027-01-15T08:10:00Z",
             "arrival":"2027-01-15T08:10:00Z"}]}}
            """)
        } else {
            (status, body) = (400, "{}")
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}

final class JourneySnapshotTests: XCTestCase {
    func testKeepsWhatIsNeededToFindTheRidesAgain() throws {
        let a = Place(kind: .stop, id: "900000001", name: "A"), b = Place(kind: .stop, id: "900000002", name: "B")
        let departs = Date(timeIntervalSince1970: 1_800_000_000)
        var leg = Leg(origin: a, destination: b, departure: departs, arrival: departs.addingTimeInterval(600),
                      line: Line(name: "S2", product: .suburban))
        leg.tripId = "run1"
        leg.plannedDeparture = departs
        leg.stopovers = [Stopover(stop: a, departure: departs), Stopover(stop: b, arrival: departs.addingTimeInterval(600))]
        let journey = Journey(legs: [leg], refreshToken: "token")
        let data = try JSONEncoder().encode(JourneySnapshot(journey))
        let restored = try JSONDecoder().decode(JourneySnapshot.self, from: data).journey
        XCTAssertEqual(restored.id, journey.id)
        XCTAssertTrue(BVGClient.haveSameRides(restored, journey))
        XCTAssertEqual(restored.legs.first?.tripId, "run1")
        XCTAssertEqual(restored.legs.first?.stopovers, leg.stopovers)
    }
}

final class StepFreeTests: XCTestCase {
    func testNamesTrainStationsWithoutAKnownLift() {
        let a = Place(kind: .stop, id: "900000001", name: "A"), b = Place(kind: .stop, id: "900000002", name: "B")
        let ride = Leg(origin: a, destination: b, line: Line(name: "U7", product: .subway))
        let bus = Leg(origin: a, destination: b, line: Line(name: "100", product: .bus))
        let database = ExitDatabase(platforms: [])
        XCTAssertEqual(database.stepFreeUnconfirmed(in: Journey(legs: [ride])), ["A", "B"])
        XCTAssertTrue(database.stepFreeUnconfirmed(in: Journey(legs: [bus])).isEmpty)
    }
}

final class StopTripRefusedTests: XCTestCase {
    func testSplitsAKnownTripWithAStopIntoItsParts() throws {
        func ride(_ line: String) -> Journey {
            let a = Place(kind: .stop, id: "900000001", name: "A"), b = Place(kind: .stop, id: "900000002", name: "B")
            return Journey(legs: [Leg(origin: a, destination: b, line: Line(name: line, product: .subway))], refreshToken: line)
        }
        let stop = TripStop(place: Place(kind: .stop, id: "900000002", name: "B"))
        let joined = StopTrips.join([ride("U7"), ride("U8")], stops: [stop])
        let token = try XCTUnwrap(joined.refreshToken.flatMap(StopTrips.Token.init))
        let restored = JourneySnapshot(joined).journey
        XCTAssertEqual(restored.stays, joined.stays)
        XCTAssertEqual(BVGClient.parts(of: restored, in: token).map { $0?.legs.first?.line?.name }, ["U7", "U8"])
        XCTAssertEqual(BVGClient.parts(of: nil, in: token).count, 2)
    }
}

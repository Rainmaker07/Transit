import XCTest
@testable import TransitKit

final class UsualLinesTests: XCTestCase {
    private func trip(_ line: String, from: String, id: String, daysAgo: Double, now: Date) -> TakenTrip {
        var leg = TakenLeg(lineName: line, product: .bus, origin: from, destination: "X", departure: nil, arrival: nil)
        leg.originId = id
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: now)
        trip.departure = now.addingTimeInterval(-daysAgo * 86_400)
        trip.legs = [leg]
        return trip
    }

    func testOftenRiddenLinesWithTheirUsualStop() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let trips = [
            trip("M19", from: "A", id: "1", daysAgo: 1, now: now), trip("M19", from: "A", id: "1", daysAgo: 2, now: now),
            trip("M19", from: "B", id: "2", daysAgo: 3, now: now),
            trip("283", from: "C", id: "3", daysAgo: 1, now: now), trip("283", from: "C", id: "3", daysAgo: 2, now: now),
            trip("S2", from: "D", id: "4", daysAgo: 90, now: now), trip("S2", from: "D", id: "4", daysAgo: 91, now: now),
            trip("S2", from: "D", id: "4", daysAgo: 92, now: now),
        ]
        let lines = UsualLines.find(in: trips, now: now)
        XCTAssertEqual(lines.map(\.name), ["M19"])
        XCTAssertEqual(lines.first?.stopId, "1")
        let notices = [Disruption(headline: "Construction", lines: ["M 19"]), Disruption(headline: "Other", lines: ["U8"])]
        XCTAssertEqual(UsualLines.relevant(notices, to: lines).map(\.headline), ["Construction"])
    }
}

final class EscalatorIndexTests: XCTestCase {
    func testFindsByTimetableName() {
        let json = #"{"stations":{"Alexanderplatz":[{"lat":52.52,"lon":13.41,"dir":"forward"},{"lat":52.52,"lon":13.41}]}}"#
        let index = EscalatorIndex.load(from: Data(json.utf8))!
        XCTAssertEqual(index.escalators(at: "S+U Alexanderplatz Bhf (Berlin)").count, 2)
        XCTAssertTrue(index.escalators(at: "Zoo").isEmpty)
    }
}

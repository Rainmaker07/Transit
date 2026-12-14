import XCTest
@testable import TransitKit

final class DelayHistoryTests: XCTestCase {
    private func ride(_ line: String, delay: Int?, cancelled: Bool = false, at minutes: Double) -> TakenLeg {
        var leg = TakenLeg(lineName: line, product: .bus, origin: "A", destination: "B",
                           departure: Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60), arrival: nil)
        leg.arrivalDelay = delay
        leg.cancelled = cancelled
        return leg
    }

    func testRecordsSummaryAndTrend() {
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride("M19", delay: 0, at: 0), ride("M19", delay: 240, at: 10), ride("M19", delay: nil, cancelled: true, at: 20),
                     ride("S2", delay: nil, at: 30)]
        let records = DelayHistory.records([trip])
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records.first?.cancelled, true)
        let summary = DelayHistory.summary(records)
        XCTAssertEqual(summary.rides, 3)
        XCTAssertEqual(summary.onTime, 1)
        XCTAssertEqual(summary.cancelled, 1)
        XCTAssertEqual(summary.worst, 240)
        XCTAssertEqual(summary.average, 120, accuracy: 0.01)
        XCTAssertNil(DelayHistory.trend(records))
    }

    func testTrendComparesLatestRides() {
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = (0..<10).map { i in ride("U8", delay: i < 5 ? 0 : 300, at: Double(i)) }
        // The five latest (i 5…9) are 5 min late, the earlier ones on time.
        XCTAssertEqual(DelayHistory.trend(DelayHistory.records([trip])) ?? 0, 300, accuracy: 0.01)
    }
}

final class RequestTimingsTests: XCTestCase {
    func testKindsAndLimit() {
        let timings = RequestTimings()
        for _ in 0..<45 { timings.record(path: "/journeys", bytes: 10, network: 1, decoding: 0.1) }
        timings.record(path: "/locations", bytes: 10, network: 0.2, decoding: 0.01)
        XCTAssertEqual(timings.latest.count, 40)
        XCTAssertEqual(timings.latest.first?.kind, "Search")
        XCTAssertEqual(RequestTimings.kind(of: "/journeys/abc"), "Refresh connection")
        XCTAssertEqual(RequestTimings.kind(of: "/stops/900/departures"), "Departures")
    }
}

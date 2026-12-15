import XCTest
@testable import TransitKit

final class RideDisruptionsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func stop(_ id: String, _ name: String) -> Place { Place(kind: .stop, id: id, name: name) }

    private func run(cancelledFrom: Int?) -> [Stopover] {
        let names = ["A", "B", "C", "D", "E"]
        return names.enumerated().map { i, name in
            var s = Stopover(stop: stop("90000000\(i)", name), arrival: t0.addingTimeInterval(Double(i) * 300))
            if let cancelledFrom, i >= cancelledFrom { s.cancelled = true }
            return s
        }
    }

    func testEndedEarlyAtMyStop() {
        // The run was planned to E but stopped at C, where I got off.
        let early = RideDisruptions.earlyEnd(stopovers: run(cancelledFrom: 3), destinationId: "900000002", destinationName: "C")
        XCTAssertEqual(early, EarlyEnd(endedAt: "C", plannedEnd: "E"))
    }

    func testEndedEarlyBeforeMyStopStillCounts() {
        let early = RideDisruptions.earlyEnd(stopovers: run(cancelledFrom: 2), destinationId: nil, destinationName: "D")
        XCTAssertEqual(early?.endedAt, "B")
    }

    func testRunThatContinuedPastMyStopDoesNotCount() {
        // I got off at B; the run ended early at C, after my stop.
        XCTAssertNil(RideDisruptions.earlyEnd(stopovers: run(cancelledFrom: 3), destinationId: "900000001", destinationName: "B"))
        XCTAssertNil(RideDisruptions.earlyEnd(stopovers: run(cancelledFrom: nil), destinationId: nil, destinationName: "C"))
    }

    func testASkippedStopInTheMiddleIsNotAnEarlyEnd() {
        var stops = run(cancelledFrom: nil)
        stops[1].cancelled = true
        XCTAssertNil(RideDisruptions.earlyEnd(stopovers: stops, destinationId: nil, destinationName: "C"))
    }

    func testCancelledDeparturesWhileWaiting() {
        let line = Line(name: "S2", product: .suburban)
        let other = Line(name: "S1", product: .suburban)
        let board = [
            Departure(tripId: "1", plannedWhen: t0.addingTimeInterval(600), direction: "S Blankenfelde", line: line, cancelled: true),
            // Another line, another direction, a departure that wasn't cancelled, and one before I arrived.
            Departure(tripId: "2", plannedWhen: t0.addingTimeInterval(660), direction: "S Blankenfelde", line: other, cancelled: true),
            Departure(tripId: "3", plannedWhen: t0.addingTimeInterval(700), direction: "S Bernau", line: line, cancelled: true),
            Departure(tripId: "4", plannedWhen: t0.addingTimeInterval(720), direction: "S Blankenfelde", line: line, cancelled: false),
            Departure(tripId: "5", plannedWhen: t0.addingTimeInterval(100), direction: "S Blankenfelde", line: line, cancelled: true),
        ]
        let found = RideDisruptions.cancelledConnections(departures: board, lineName: "S 2", direction: "S Blankenfelde",
                                                         arrivedAtStop: t0.addingTimeInterval(300), tookDeparture: t0.addingTimeInterval(1200))
        XCTAssertEqual(found, [CancelledDeparture(plannedTime: t0.addingTimeInterval(600), direction: "S Blankenfelde")])
    }

    func testLogAndSummary() {
        let a = stop("900000001", "S Marienfelde"), b = stop("900000002", "S Südkreuz")
        var leg = Leg(origin: a, destination: b, departure: t0.addingTimeInterval(1200), arrival: t0.addingTimeInterval(1800),
                      line: Line(name: "S2", product: .suburban))
        leg.plannedDeparture = t0.addingTimeInterval(1200)
        var trip = TakenTrip(journey: Journey(legs: [leg]), recordedAt: t0)
        trip.legs[0].endedEarly = EarlyEnd(endedAt: "S Südkreuz", plannedEnd: "S Blankenfelde")
        trip.legs[0].cancelledBefore = [CancelledDeparture(plannedTime: t0.addingTimeInterval(600), direction: nil)]
        let records = DisruptionLog.records([trip])
        XCTAssertEqual(records.count, 2)
        let summary = DisruptionLog.summary(records)
        XCTAssertEqual(summary.first?.lineName, "S2")
        XCTAssertEqual(summary.first?.endedEarly, 1)
        XCTAssertEqual(summary.first?.cancelled, 1)
        XCTAssertEqual(summary.first?.waited, 600)
    }
}

import XCTest
@testable import TransitKit

private let start = Date(timeIntervalSince1970: 1_780_000_000)
private func stop(_ name: String) -> Place { Place(kind: .stop, id: "9000\(name)", name: name) }
private var home: Place { stop("Home") }
private var shop: Place { stop("Shop") }
private var friend: Place { stop("Friend") }

private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

private func ride(_ from: Place, _ to: Place, _ leaves: Double, _ arrives: Double, line: String = "U8") -> Leg {
    var leg = Leg(origin: from, destination: to, departure: at(leaves), arrival: at(arrives), line: Line(name: line, product: .subway))
    leg.tripId = "\(line)-\(leaves)"
    return leg
}

private func trip(_ from: Place, _ to: Place, _ leaves: Double, _ arrives: Double, line: String = "U8") -> Journey {
    Journey(legs: [ride(from, to, leaves, arrives, line: line)], refreshToken: "\(from.name)-\(to.name)-\(leaves)")
}

/// Every ten minutes, eight minutes long.
private func timetable(_ from: Place, _ to: Place, _ time: BVGClient.TimeReference?) -> [Journey] {
    let runs = stride(from: 0.0, through: 200, by: 10).map { trip(from, to, $0, $0 + 8) }
    switch time {
    case let .arrival(date): return Array(runs.filter { $0.arrival! <= date }.suffix(3))
    case let .departure(date): return Array(runs.filter { $0.departure! >= date }.prefix(3))
    case nil: return Array(runs.prefix(3))
    }
}

/// Trips with stops on the way, changes that no longer work, and which alerts are sent again.
final class StopTripTests: XCTestCase {
    func testStaysBetweenTheParts() async throws {
        let stops = [TripStop(place: shop, minutes: 15)]
        let found = try await StopTrips.find(from: home, to: friend, stops: stops, time: nil) { from, to, time in
            timetable(from, to, time)
        }
        XCTAssertEqual(found.count, 3)
        // There at 8, ready at 23, the next one goes at 30.
        XCTAssertEqual(found[0].legs.map(\.departure), [at(0), at(30)])
        XCTAssertEqual(found[0].stays, [Stay(legIndex: 1, place: shop, minutes: 15)])
        XCTAssertEqual(found[0].transfers, 0, "getting back on after a stay isn't a change")
        XCTAssertEqual(found[1].legs.map(\.departure), [at(10), at(40)])
    }

    func testArriveByIsPlannedFromTheEnd() async throws {
        let stops = [TripStop(place: shop, minutes: 15)]
        let found = try await StopTrips.find(from: home, to: friend, stops: stops, time: .arrival(at(60))) { from, to, time in
            timetable(from, to, time)
        }
        let last = try XCTUnwrap(found.last)
        XCTAssertEqual(last.arrival, at(58))
        // Back on at 50, so off by 35: the one leaving at 20.
        XCTAssertEqual(last.departure, at(20))
    }

    func testLeavingEarlierForTheSameArrivalIsLeftOut() async throws {
        let stops = [TripStop(place: shop, minutes: 0)]
        let early = trip(home, shop, 0, 8), later = trip(home, shop, 5, 13), onward = trip(shop, friend, 20, 30)
        let found = try await StopTrips.find(from: home, to: friend, stops: stops, time: nil) { from, _, _ in
            from.name == "Home" ? [early, later] : [onward]
        }
        XCTAssertEqual(found.map(\.departure), [at(5)])
    }

    func testTokenKeepsPartsAndStops() throws {
        let joined = StopTrips.join([trip(home, shop, 0, 8), trip(shop, friend, 30, 38)], stops: [TripStop(place: shop, minutes: 20)])
        let text = try XCTUnwrap(joined.refreshToken)
        XCTAssertTrue(StopTrips.isToken(text))
        let token = try XCTUnwrap(StopTrips.Token(text))
        XCTAssertEqual(token.parts.map(\.token), ["Home-Shop-0.0", "Shop-Friend-30.0"])
        XCTAssertEqual(token.stops.first?.minutes, 20)
        XCTAssertNil(StopTrips.Token("¶HKI¶T$A=1"))
        // Without a token for a part, the whole can't be refreshed.
        XCTAssertNil(StopTrips.join([Journey(legs: [ride(home, shop, 0, 8)])], stops: []).refreshToken)
    }

    // MARK: Changes that no longer work

    func testMissedChangeIsToldOnce() {
        var journey = Journey(legs: [ride(home, shop, 0, 8), ride(shop, friend, 10, 18, line: "U1")])
        let told = TripAlerts.Told(journey)
        XCTAssertTrue(MissedChange.all(in: journey).isEmpty)
        journey.legs[0].arrival = at(12)
        let alert = TripAlerts.change(from: told, to: journey, now: at(1))
        XCTAssertEqual(alert?.kind, .missed)
        XCTAssertEqual(alert?.title, "You will miss the U1")
        XCTAssertNil(TripAlerts.change(from: .init(journey), to: journey, now: at(1)))
        // No reminder to get off a train that isn't caught.
        let plan = TripAlerts.plan(for: journey, speed: .normal, now: at(-30))
        XCTAssertEqual(plan.filter { $0.kind == .getOff }.count, 1)
        XCTAssertTrue(plan.last?.body.contains("leaves before you get there") ?? false)
    }

    func testCancelledRidesHaveNoReminders() {
        var journey = Journey(legs: [ride(home, shop, 0, 8), ride(shop, friend, 10, 18, line: "U1")])
        journey.legs[1].cancelled = true
        let plan = TripAlerts.plan(for: journey, speed: .normal, now: at(-30))
        XCTAssertEqual(plan.map(\.kind), [.leave, .getOff])
        XCTAssertTrue(plan[1].body.hasPrefix("The U1 from here is cancelled"))
        journey.legs[0].cancelled = true
        XCTAssertTrue(TripAlerts.plan(for: journey, speed: .normal, now: at(-30)).isEmpty)
    }

    func testACancellationThatComesBackIsToldAgain() {
        let running = trip(home, shop, 0, 8)
        var cancelled = running
        cancelled.legs[0].cancelled = true
        var told = TripAlerts.Told(cancelled)
        told.settle(with: running)
        XCTAssertEqual(TripAlerts.change(from: told, to: cancelled)?.kind, .cancelled)
    }

    // MARK: Commute alerts

    func testAGrowingDelayIsToldAgain() throws {
        func late(_ minutes: Int) -> CommuteAlert { CommuteAlert(kind: .delayed, title: "", body: "", minutes: minutes) }
        var sent = Set<String>()
        sent.insert(try XCTUnwrap(late(4).keyToSend(prefix: "p|2026-01-01", sent: sent)))
        XCTAssertNil(late(6).keyToSend(prefix: "p|2026-01-01", sent: sent))
        sent.insert(try XCTUnwrap(late(9).keyToSend(prefix: "p|2026-01-01", sent: sent)))
        XCTAssertNil(late(12).keyToSend(prefix: "p|2026-01-01", sent: sent))
        XCTAssertNotNil(late(4).keyToSend(prefix: "p|2026-01-02", sent: sent), "another day")
        let other = CommuteAlert(kind: .weather, title: "", body: "")
        XCTAssertEqual(other.keyToSend(prefix: "p|d", sent: []), "p|d|weather")
        XCTAssertNil(other.keyToSend(prefix: "p|d", sent: ["p|d|weather"]))
    }

    func testReplacedConnectionNamesTheNewOne() {
        let plan = CommutePlan(name: "Work", from: home, to: friend)
        var lost = trip(home, friend, 0, 8)
        lost.legs[0].cancelled = true
        let alert = CommuteAlert.replaced(plan, lost: lost, by: trip(home, friend, 10, 18, line: "U7"))
        XCTAssertEqual(alert.kind, .cancelled)
        XCTAssertEqual(alert.title, "Work: U8 is cancelled")
        XCTAssertTrue(alert.body.contains("instead with U7"))
    }

    func testTheFirstThatRuns() {
        var cancelled = trip(home, shop, 0, 8)
        cancelled.legs[0].cancelled = true
        let missed = Journey(legs: [ride(home, shop, 1, 8), ride(shop, friend, 7, 18, line: "U1")])
        let good = trip(home, friend, 5, 20)
        XCTAssertEqual([cancelled, missed, good].firstThatRuns, good)
        XCTAssertEqual([cancelled, missed].firstThatRuns, missed)
        XCTAssertNil([cancelled].firstThatRuns)
    }

    func testNoticesWithTheSameTitleStayApart() {
        let line = Line(name: "U8", product: .subway)
        func notice(_ text: String) -> Remark { Remark(type: "warning", summary: "Lift out of order", text: text) }
        let found = Disruption.collect([(line, [notice("At Hermannplatz.")]), (line, [notice("At Alexanderplatz."), notice("At Hermannplatz.")])])
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(Set(found.map(\.id)).count, 2)
    }
}

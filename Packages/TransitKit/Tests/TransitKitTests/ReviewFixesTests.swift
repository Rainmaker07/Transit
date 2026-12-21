import XCTest
@testable import TransitKit

final class ReviewFixesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let home = Place(kind: .location, id: "home", name: "Gartenweg 1")
    private let work = Place(kind: .location, id: "work", name: "Am Feld 3")
    private let a = Place(kind: .stop, id: "1", name: "U Rudow")
    private let b = Place(kind: .stop, id: "2", name: "S Grünau")

    private func ride(late minutes: Double = 0) -> Leg {
        var leg = Leg(origin: a, destination: b, departure: start, arrival: start.addingTimeInterval(1200),
                      line: Line(name: "X11", product: .bus))
        leg.arrival = leg.arrival?.addingTimeInterval(minutes * 60)
        leg.arrivalDelay = Int(minutes * 60)
        return leg
    }

    // MARK: Dates

    func testDatesAreReadLikeTheSystemReadsThem() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        for zone in [0, 3600, 7200, -34_200] {
            formatter.timeZone = TimeZone(secondsFromGMT: zone)
            for step in 1..<800 {
                // Four months or so apart in odd steps, over leap years and ends of months.
                let date = Date(timeIntervalSince1970: Double(step) * 5_270_399)
                let text = formatter.string(from: date)
                XCTAssertEqual(TransitDate.fast(text), date, text)
            }
        }
    }

    func testOtherFormsOfDatesAreLeftToTheSystem() {
        XCTAssertNil(TransitDate.fast("2026-02-30T10:00:00Z"))
        XCTAssertNil(TransitDate.fast("2026-12-21T10:00:00.000Z"))
        XCTAssertNil(TransitDate.fast("2026-12-21 10:00:00Z"))
        XCTAssertNil(TransitDate.fast(""))
        XCTAssertEqual(TransitDate.parse("2026-12-21T10:00:00.000Z"), TransitDate.parse("2026-12-21T11:00:00+01:00"))
    }

    // MARK: Walks added to an address

    func testAddedWalksComeBackAfterARefresh() {
        let walks = AddedWalks(start: .init(address: home, stop: a, metres: 960, seconds: 720),
                               end: .init(address: work, stop: b, metres: 480, seconds: 360))
        let journey = Journey(legs: [ride()], refreshToken: "t").adding(walks)
        XCTAssertEqual(journey.addedWalks, walks)
        XCTAssertEqual(journey.withoutAddedWalks.legs, [ride()])
        // The timetable answers with the ride alone, now five minutes late.
        let fresh = Journey(legs: [ride(late: 5)], refreshToken: "t").adding(journey.addedWalks)
        XCTAssertEqual(fresh.legs.count, journey.legs.count)
        XCTAssertEqual(fresh.arrival, journey.arrival?.addingTimeInterval(300))
        XCTAssertEqual(fresh.legs.last?.plannedArrival, journey.legs.last?.plannedArrival)
        XCTAssertEqual(fresh.legs.last?.arrivalDelay, 300)
        XCTAssertNil(Journey(legs: [ride()]).addedWalks)
    }

    func testTheServerIsToldTheTimetablesOwnTimes() {
        let walks = AddedWalks(end: .init(address: work, stop: b, metres: 480, seconds: 360))
        let journey = Journey(legs: [ride()], refreshToken: "t").adding(walks)
        let watch = PushProtocol.Watch(journey: journey, token: "x", kind: .trip, title: "")
        XCTAssertEqual(watch?.arrival, ride().arrival)
        XCTAssertEqual(watch?.destination, "Am Feld 3")
    }

    // MARK: Alerts

    func testASlowlyGrowingDelayIsTold() {
        let told = TripAlerts.Told(Journey(legs: [ride()]))
        XCTAssertNil(TripAlerts.change(from: told, to: Journey(legs: [ride(late: 2)])))
        XCTAssertEqual(TripAlerts.change(from: told, to: Journey(legs: [ride(late: 4)]))?.kind, .late)
    }

    // MARK: Servers

    func testOnlyAServersOwnTroubleCountsAgainstIt() {
        XCTAssertTrue(TimetableServers.isServerFault(URLError(.timedOut)))
        XCTAssertTrue(TimetableServers.isServerFault(BVGError.http(status: 503, message: nil)))
        XCTAssertFalse(TimetableServers.isServerFault(URLError(.notConnectedToInternet)))
        XCTAssertFalse(TimetableServers.isServerFault(BVGError.http(status: 404, message: nil)))
        XCTAssertFalse(TimetableServers.isServerFault(BVGError.http(status: 500, message: "H890: journeys search unsuccessful")))
        XCTAssertFalse(TimetableServers.isServerFault(CancellationError()))
    }

    // MARK: Names

    func testNamesAreTheSameTheSecondTime() {
        for name in ["S+U Alexanderplatz Bhf (Berlin)", "U Rathaus Steglitz"] {
            XCTAssertEqual(StationName.key(name), StationName.key(name))
        }
        XCTAssertEqual(PlatformExitInfo.normalizeLine("re 1"), "RE1")
        XCTAssertEqual(PlatformExitInfo.normalizeLine("U8"), "U8")
    }
}

import XCTest
@testable import TransitKit

final class CommuteTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private let home = Place(kind: .location, id: "home", name: "Home")
    private let work = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz")
    private let a = Place(kind: .stop, id: "1", name: "U Hermannplatz")
    private let b = Place(kind: .stop, id: "2", name: "U Kottbusser Tor")

    /// Friday 11 December 2026, the given time in Berlin.
    private func friday(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: minute))!
    }

    private func plan(_ timing: CommutePlan.Timing = .leaveAt, at time: TimeOfDay = TimeOfDay(hour: 7, minute: 30)) -> CommutePlan {
        CommutePlan(name: "Work", from: home, to: work, timing: timing, time: time)
    }

    private func journey(leaving: Date, line: String = "U8", delay: Int? = nil, cancelled: Bool = false,
                         walk: Int? = nil, change: TimeInterval = 240) -> Journey {
        var ride = Leg(origin: a, destination: b, departure: leaving, arrival: leaving.addingTimeInterval(300),
                       line: Line(name: line, product: .subway))
        ride.departureDelay = delay.map { $0 * 60 }
        ride.cancelled = cancelled
        var legs = [ride]
        if let walk {
            var walking = Leg(origin: b, destination: b, walking: true)
            walking.distance = walk
            let next = Leg(origin: b, destination: work, departure: leaving.addingTimeInterval(300 + change),
                           arrival: leaving.addingTimeInterval(900), line: Line(name: "U1", product: .subway))
            legs += [walking, next]
        }
        return Journey(legs: legs)
    }

    func testRunsOnWeekdaysExtraAndSkippedDays() {
        var commute = plan()
        let saturday = friday(8).addingTimeInterval(86_400)
        XCTAssertTrue(commute.runs(on: friday(8), calendar: calendar))
        XCTAssertFalse(commute.runs(on: saturday, calendar: calendar))

        commute.extraDays = [CommutePlan.dayKey(saturday, calendar: calendar)]
        commute.skippedDays = [CommutePlan.dayKey(friday(8), calendar: calendar)]
        XCTAssertFalse(commute.runs(on: friday(8), calendar: calendar))
        XCTAssertTrue(commute.runs(on: saturday, calendar: calendar))
    }

    func testOccurrencesSkipTheWeekend() {
        let next = plan().occurrences(after: friday(9), count: 2, calendar: calendar)
        // After Friday 9:00 (more than 30 min past 7:30): Monday and Tuesday.
        XCTAssertEqual(next.map { calendar.component(.weekday, from: $0) }, [2, 3])
        XCTAssertEqual(next.first.map { TimeOfDay($0, calendar: calendar) }, TimeOfDay(hour: 7, minute: 30))
    }

    func testOccurrenceJustPassedStillCounts() {
        let next = plan().occurrences(after: friday(7, 45), count: 1, calendar: calendar)
        XCTAssertEqual(next.first, friday(7, 30))
    }

    func testPickLeaveAtTakesTheFirstOneFromTheTime() {
        let early = journey(leaving: friday(7, 20))
        let first = journey(leaving: friday(7, 32))
        let later = journey(leaving: friday(7, 42))
        XCTAssertEqual(plan().pick(from: [early, later, first], due: friday(7, 30)), first)
    }

    func testPickArriveByTakesTheLatestInTime() {
        let commute = plan(.arriveBy, at: TimeOfDay(hour: 8, minute: 0))
        let early = journey(leaving: friday(7, 30))  // arrives 7:35
        let best = journey(leaving: friday(7, 50))   // arrives 7:55
        let late = journey(leaving: friday(7, 58))   // arrives 8:03
        XCTAssertEqual(commute.pick(from: [early, late, best], due: friday(8)), best)
    }

    func testPickPrefersLinesAndSkipsCancelled() {
        var commute = plan()
        commute.preferences.preferredLines = ["M41"]
        let u8 = journey(leaving: friday(7, 31))
        let m41 = journey(leaving: friday(7, 40), line: "M41")
        let cancelled = journey(leaving: friday(7, 35), line: "M41", cancelled: true)
        XCTAssertEqual(commute.pick(from: [u8, cancelled, m41], due: friday(7, 30)), m41)
    }

    func testPreferencesQuery() {
        let prefs = ConnectionPreferences(via: a, avoid: [.bus], maxTransfers: 1, transferBuffer: 3, stepFree: true, bike: true)
        let items = Dictionary(uniqueKeysWithValues: prefs.queryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["via"], "1")
        XCTAssertEqual(items["transfers"], "1")
        XCTAssertEqual(items["transferTime"], "3")
        XCTAssertEqual(items["accessibility"], "complete")
        XCTAssertEqual(items["bike"], "true")
        XCTAssertNil(items["bus"], "avoided modes are merged by the client")
    }

    func testTightChangeAtYourPace() {
        // 400 m to walk with 4 min: fine at 6 km/h (4 min), too tight at 3.6 km/h (6.7 min).
        let trip = journey(leaving: friday(7, 30), walk: 400, change: 240)
        XCTAssertTrue(ChangeCheck.tightChanges(in: trip, speed: WalkingSpeed(kmh: 6.5)).isEmpty)
        let tight = ChangeCheck.tightChanges(in: trip, speed: .slow)
        XCTAssertEqual(tight.count, 1)
        XCTAssertEqual(tight.first?.nextLegIndex, 2)
        XCTAssertEqual(tight.first?.station, "U Kottbusser Tor")
        // The minimum time to change counts too.
        XCTAssertTrue(ChangeCheck.tightChanges(in: trip, speed: WalkingSpeed(kmh: 6.5), buffer: 2).isEmpty)
        XCTAssertEqual(ChangeCheck.tightChanges(in: trip, speed: WalkingSpeed(kmh: 6.5), buffer: 5).count, 1)
    }

    func testAlerts() {
        let commute = plan()
        XCTAssertTrue(CommuteAlert.check(commute, journey: journey(leaving: friday(7, 32)), speed: .normal).isEmpty)
        XCTAssertTrue(CommuteAlert.check(commute, journey: journey(leaving: friday(7, 32), delay: 2), speed: .normal).isEmpty)

        let late = CommuteAlert.check(commute, journey: journey(leaving: friday(7, 32), delay: 6), speed: .normal)
        XCTAssertEqual(late.map(\.kind), [.delayed])
        XCTAssertEqual(late.first?.title, "Work: U8 +6 min")

        let gone = CommuteAlert.check(commute, journey: journey(leaving: friday(7, 32), delay: 6, cancelled: true), speed: .normal)
        XCTAssertEqual(gone.map(\.kind), [.cancelled])

        var disrupted = journey(leaving: friday(7, 32))
        disrupted.legs[0].remarks = [Remark(type: "warning", summary: "U8: Bauarbeiten", text: "Ersatzverkehr")]
        XCTAssertEqual(CommuteAlert.check(commute, journey: disrupted, speed: .normal).map(\.kind), [.disruption])
    }

    func testSaysWhenArriveByIsMissed() {
        let commute = plan(.arriveBy, at: TimeOfDay(hour: 8, minute: 0))
        let trip = journey(leaving: friday(7, 58)) // arrives 8:03
        XCTAssertEqual(CommuteAlert.check(commute, journey: trip, speed: .normal, arriveBy: friday(8)).map(\.kind), [.late])
        XCTAssertTrue(CommuteAlert.check(commute, journey: trip, speed: .normal, arriveBy: friday(8, 10)).isEmpty)
    }

    func testPlanRoundTrip() throws {
        var commute = plan(.arriveBy, at: TimeOfDay(hour: 9, minute: 15))
        commute.preferences = ConnectionPreferences(via: a, avoid: [.bus, .tram], maxTransfers: 2, preferredLines: ["U8"])
        let back = try JSONDecoder().decode(CommutePlan.self, from: JSONEncoder().encode(commute))
        XCTAssertEqual(back, commute)
    }

    func testDecodesRemarks() throws {
        let json = """
        {"origin": {"type": "stop", "id": "1", "name": "A"}, "destination": {"type": "stop", "id": "2", "name": "B"},
         "line": {"name": "U8", "product": "subway"},
         "remarks": [{"type": "warning", "summary": "Bauarbeiten", "text": "Zwischen A und B Ersatzverkehr."},
                     {"type": "hint", "code": "FB", "text": "Fahrradmitnahme möglich"}]}
        """
        let leg = try JSONDecoder.transit.decode(Leg.self, from: Data(json.utf8))
        XCTAssertEqual(leg.remarks?.count, 2)
        XCTAssertEqual(leg.remarks?.first?.type, "warning")
    }
}

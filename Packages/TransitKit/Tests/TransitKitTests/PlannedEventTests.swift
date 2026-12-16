import XCTest
@testable import TransitKit

final class PlannedEventTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func day(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: d))! }

    func testNightShiftEndsNextDay() {
        let night = ShiftTemplate.defaults[2]
        XCTAssertTrue(night.endsNextDay)
        let i = night.interval(on: day(10), calendar: cal)
        XCTAssertEqual(i.end.timeIntervalSince(i.start), 8 * 3600, accuracy: 1)
    }

    func testEventShowsOnBothDaysWhenOverMidnight() {
        let events = PlannedEvents.shifts(template: ShiftTemplate.defaults[2], days: [day(10)], calendar: cal)
        XCTAssertEqual(PlannedEvents.events(events, on: day(10), calendar: cal).count, 1)
        XCTAssertEqual(PlannedEvents.events(events, on: day(11), calendar: cal).count, 1)
        XCTAssertEqual(PlannedEvents.events(events, on: day(12), calendar: cal).count, 0)
    }

    func testUpcomingSkipsFinished() {
        let events = PlannedEvents.shifts(template: ShiftTemplate.defaults[0], days: [day(10), day(12)], calendar: cal)
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 15))!
        XCTAssertEqual(PlannedEvents.upcoming(events, after: now).count, 1)
    }

    func testHours() {
        let events = PlannedEvents.shifts(template: ShiftTemplate.defaults[0], days: [day(10), day(12)], calendar: cal)
        XCTAssertEqual(PlannedEvents.hours(events, labelID: "work", from: day(1), to: day(31)), 16, accuracy: 0.01)
    }

    func testRoundTrip() throws {
        let e = PlannedEvent(title: "Dinner", labelID: "friends", start: day(10), end: day(10).addingTimeInterval(7200))
        let back = try JSONDecoder().decode(PlannedEvent.self, from: JSONEncoder().encode(e))
        XCTAssertEqual(back, e)
    }
}

final class CalendarCommuteTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func plan(edge: CommutePlan.CalendarEdge, buffer: Int? = nil) -> CommutePlan {
        let p = Place(kind: .stop, id: "1", name: "A")
        return CommutePlan(name: "Work", from: p, to: p, weekdays: [], calendarLabelID: "work", calendarEdge: edge, bufferMinutes: buffer)
    }

    private func events() -> [PlannedEvent] {
        let day = { (d: Int) in self.cal.date(from: DateComponents(year: 2026, month: 3, day: d))! }
        return PlannedEvents.shifts(template: ShiftTemplate.defaults[1], days: [day(10), day(12)], calendar: cal)
            + [PlannedEvent(title: "Dinner", labelID: "friends", start: day(11), end: day(11).addingTimeInterval(3600))]
    }

    func testToWorkArrivesByShiftStart() {
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 8))!
        let due = plan(edge: .start, buffer: 10).occurrences(after: now, calendar: cal, events: events())
        XCTAssertEqual(due.count, 2)
        XCTAssertEqual(cal.component(.hour, from: due[0]), 13)
        XCTAssertEqual(cal.component(.minute, from: due[0]), 50)
        XCTAssertEqual(plan(edge: .start).effectiveTiming, .arriveBy)
    }

    func testHomeLeavesAtShiftEnd() {
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 8))!
        let due = plan(edge: .end).occurrences(after: now, calendar: cal, events: events())
        XCTAssertEqual(cal.component(.hour, from: due[0]), 22)
        XCTAssertEqual(plan(edge: .end).effectiveTiming, .leaveAt)
    }

    func testNoShiftsMeansNothingDue() {
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 13))!
        XCTAssertTrue(plan(edge: .start).occurrences(after: now, calendar: cal, events: events()).isEmpty)
    }

    func testSkippedDayIsLeftOut() {
        var p = plan(edge: .start)
        p.skippedDays = ["2026-03-10"]
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        XCTAssertEqual(p.occurrences(after: now, calendar: cal, events: events()).count, 1)
    }
}

final class UsualLeaveTimeTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }

    private func day(_ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 3, day: d))!
    }

    func testTemplateLeaveTimeBecomesAnEventLeaveDate() {
        let early = ShiftTemplate(name: "Early", start: TimeOfDay(hour: 6, minute: 0), end: TimeOfDay(hour: 14, minute: 0),
                                  leave: TimeOfDay(hour: 5, minute: 20))
        let events = PlannedEvents.shifts(template: early, days: [day(10)], calendar: calendar)
        XCTAssertEqual(events.first?.leaveAt, calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 5, minute: 20)))
    }

    func testALeaveTimeAfterTheStartIsTheEveningBefore() {
        let night = ShiftTemplate(name: "Night", start: TimeOfDay(hour: 0, minute: 30), end: TimeOfDay(hour: 8, minute: 0),
                                  leave: TimeOfDay(hour: 23, minute: 50))
        XCTAssertEqual(night.leaveDate(on: day(10), calendar: calendar),
                       calendar.date(from: DateComponents(year: 2027, month: 3, day: 9, hour: 23, minute: 50)))
        XCTAssertNil(ShiftTemplate(name: "X", start: TimeOfDay(hour: 9, minute: 0), end: TimeOfDay(hour: 17, minute: 0))
            .leaveDate(on: day(10), calendar: calendar))
    }

    func testCommuteLeavesAtTheShiftsUsualTimeElseArrivesBeforeTheStart() {
        let start = calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 6))!
        let leave = calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 5, minute: 20))!
        let withLeave = PlannedEvent(title: "Early", labelID: "work", start: start, end: start.addingTimeInterval(8 * 3600), leaveAt: leave)
        let without = PlannedEvent(title: "Early", labelID: "work", start: start.addingTimeInterval(86_400),
                                   end: start.addingTimeInterval(86_400 + 8 * 3600))
        let place = Place(kind: .stop, id: "1", name: "A")
        let plan = CommutePlan(name: "Work", from: place, to: place, calendarLabelID: "work", calendarEdge: .start, bufferMinutes: 30)
        let now = start.addingTimeInterval(-86_400)
        let due = plan.occurrences(after: now, count: 2, calendar: calendar, events: [withLeave, without])
        XCTAssertEqual(due, [leave, start.addingTimeInterval(86_400 - 30 * 60)])
        XCTAssertEqual(plan.timing(for: due[0], events: [withLeave, without]), .leaveAt)
        XCTAssertEqual(plan.timing(for: due[1], events: [withLeave, without]), .arriveBy)
    }

    func testOldSavedEventsStillLoad() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var event = PlannedEvent(title: "x", start: start, end: start)
        event.leaveAt = nil
        let data = try JSONEncoder().encode(event)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["leaveAt"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(PlannedEvent.self, from: old).leaveAt)
    }
}

final class CalendarOnlyPlanTests: XCTestCase {
    func testOldWeekdayTripNowFollowsWorkShifts() {
        let p = Place(kind: .stop, id: "1", name: "A")
        let old = CommutePlan(name: "Work", from: p, to: p, weekdays: [2, 3], timing: .leaveAt)
        let kept = CommutePlan(name: "Home", from: p, to: p, calendarLabelID: "late", calendarEdge: .end, bufferMinutes: 10)
        let result = CommutePlan.followingCalendar([old, kept])
        XCTAssertEqual(result[0].calendarLabelID, EventLabel.work.id)
        XCTAssertEqual(result[0].calendarEdge, .start)
        XCTAssertTrue(result[0].followsCalendar)
        XCTAssertEqual(result[1], kept)
    }
}

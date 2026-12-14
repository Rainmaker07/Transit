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

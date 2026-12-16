import XCTest
@testable import TransitKit

final class NextTripTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private let home = Coordinate(latitude: 52.4870, longitude: 13.4240)
    private let far = Coordinate(latitude: 52.5500, longitude: 13.3500)

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        // December 2026: the 7th is a Monday.
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func trip(from start: Coordinate, to name: String, id: String, at departure: Date) -> TakenTrip {
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: departure)
        var walk = TakenLeg(lineName: nil, product: nil, origin: "Current Location", destination: "Stop",
                            departure: departure, arrival: departure.addingTimeInterval(300), walking: true)
        walk.originPoint = start
        var ride = TakenLeg(lineName: "U8", product: .subway, origin: "Stop", destination: name,
                            departure: departure.addingTimeInterval(300), arrival: departure.addingTimeInterval(1200))
        ride.destinationId = id
        trip.departure = departure
        trip.legs = [walk, ride]
        return trip
    }

    private var history: [TakenTrip] {
        // Weekday mornings from home to work, evenings from home to the gym; from far away to a café.
        var list: [TakenTrip] = []
        for day in [7, 8, 9, 10] {
            list.append(trip(from: home, to: "Work", id: "w", at: date(day: day, hour: 8)))
        }
        for day in [7, 9, 10] {
            list.append(trip(from: home, to: "Gym", id: "g", at: date(day: day, hour: 18)))
        }
        for day in [7, 8, 9] {
            list.append(trip(from: far, to: "Cafe", id: "c", at: date(day: day, hour: 8, minute: 10)))
        }
        return list
    }

    func testTimeOfDayDecidesBetweenTripsFromTheSamePlace() {
        let morning = NextTripSuggester.best(from: history, here: home, now: date(day: 14, hour: 8, minute: 5), calendar: calendar)
        XCTAssertEqual(morning?.destination.name, "Work")
        let evening = NextTripSuggester.best(from: history, here: home, now: date(day: 14, hour: 17, minute: 50), calendar: calendar)
        XCTAssertEqual(evening?.destination.name, "Gym")
    }

    func testPlaceDecidesAtTheSameHour() {
        let there = NextTripSuggester.best(from: history, here: far, now: date(day: 14, hour: 8, minute: 5), calendar: calendar)
        XCTAssertEqual(there?.destination.name, "Cafe")
    }

    func testTooLittleOrWrongHourGivesNothing() {
        XCTAssertNil(NextTripSuggester.best(from: history, here: home, now: date(day: 14, hour: 3), calendar: calendar))
        XCTAssertNil(NextTripSuggester.best(from: Array(history.prefix(1)), here: home, now: date(day: 14, hour: 8), calendar: calendar))
        XCTAssertNil(NextTripSuggester.best(from: [], here: home, now: .now, calendar: calendar))
    }

    func testLikeDaysCountMore() {
        // A Saturday morning (weekend) fits weekday mornings less than a Monday does.
        let monday = NextTripSuggester.best(from: history, here: home, now: date(day: 14, hour: 8), calendar: calendar)
        let saturday = NextTripSuggester.best(from: history, here: home, now: date(day: 12, hour: 8), calendar: calendar)
        XCTAssertNotNil(monday)
        XCTAssertTrue((saturday?.score ?? 0) < (monday?.score ?? 0))
    }

    func testNotWhereYouAlreadyAre() {
        var trips = history
        // Work is known to lie next to the user.
        for i in trips.indices where trips[i].legs.last?.destination == "Work" {
            trips[i].legs[trips[i].legs.count - 1].destinationPoint = home
        }
        let result = NextTripSuggester.best(from: trips, here: home, now: date(day: 14, hour: 8), calendar: calendar)
        XCTAssertNotEqual(result?.destination.name, "Work")
    }

    func testMidnightWrapsAround() {
        XCTAssertEqual(NextTripSuggester.minuteDistance(23 * 60 + 50, 10), 20)
    }
}

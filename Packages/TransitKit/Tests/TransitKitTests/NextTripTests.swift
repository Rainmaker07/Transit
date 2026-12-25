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

    func testTheLatestNameOfADestinationWins() {
        var trips = history
        trips.append(trip(from: home, to: "New Work", id: "w", at: date(day: 11, hour: 8)))
        for order in [trips, trips.reversed()] {
            let best = NextTripSuggester.best(from: order, here: home, now: date(day: 14, hour: 8), calendar: calendar)
            XCTAssertEqual(best?.destination.name, "New Work")
        }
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

    func testATripTakenOnceOrTwiceIsNotSuggested() {
        let now = date(day: 14, hour: 16, minute: 10)
        var trips = [trip(from: home, to: "Friend", id: "f", at: date(day: 11, hour: 16)),
                     // The same day again, or recorded twice: still one day.
                     trip(from: home, to: "Friend", id: "f", at: date(day: 11, hour: 16, minute: 5)),
                     trip(from: home, to: "Friend", id: "f", at: date(day: 11, hour: 16, minute: 10))]
        XCTAssertNil(NextTripSuggester.best(from: trips, here: home, now: now, calendar: calendar))
        trips.append(trip(from: home, to: "Friend", id: "f", at: date(day: 10, hour: 16)))
        XCTAssertNil(NextTripSuggester.best(from: trips, here: home, now: now, calendar: calendar))
        trips.append(trip(from: home, to: "Friend", id: "f", at: date(day: 9, hour: 16)))
        XCTAssertEqual(NextTripSuggester.best(from: trips, here: home, now: now, calendar: calendar)?.matches, 3)
    }

    func testAnotherHabitIsFoundBehindATripTakenOften() {
        // Many trips on one day must not hide a real habit.
        let once = (0..<8).map { trip(from: home, to: "Friend", id: "f", at: date(day: 11, hour: 8, minute: $0)) }
        let best = NextTripSuggester.best(from: history + once, here: home, now: date(day: 14, hour: 8), calendar: calendar)
        XCTAssertEqual(best?.destination.name, "Work")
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

final class TransferRiskTests: XCTestCase {
    private func place(_ id: String) -> Place { Place(kind: .stop, id: id, name: "Stop \(id)") }
    private func t(_ minute: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(minute) * 60) }

    private func ride(_ from: String, _ to: String, _ line: String, _ dep: Int, _ arr: Int, trip: String) -> Leg {
        var leg = Leg(origin: place(from), destination: place(to), departure: t(dep), arrival: t(arr),
                      line: Line(name: line, product: .suburban))
        leg.tripId = trip
        return leg
    }

    /// The first journey: bus to X, then the 10:20 train. The second: another bus, then the 10:10 train.
    private func journeys(busDelaySeconds: Int, plannedBusArrival: Int = 10) -> [Journey] {
        var bus = ride("A", "X", "M19", 0, plannedBusArrival, trip: "bus1")
        bus.arrival = t(plannedBusArrival).addingTimeInterval(Double(busDelaySeconds))
        let late = ride("X", "Y", "S2", 20, 40, trip: "s2-late")
        let early = ride("X", "Y", "S2", 10, 30, trip: "s2-early")
        let other = ride("A", "X", "283", -10, 5, trip: "bus2")
        return [Journey(legs: [bus, late]), Journey(legs: [other, early])]
    }

    func testChangeMissedByOneMinuteIsKeptAsAnOption() {
        let misses = TransferRisks.nearMisses(in: journeys(busDelaySeconds: 60))
        XCTAssertEqual(misses.count, 1)
        let miss = misses[0]
        XCTAssertEqual(miss.legs.map { $0.line?.name }, ["M19", "S2"])
        XCTAssertEqual(miss.arrival, t(30))
        XCTAssertEqual(miss.transferRisk?.lateBy, 60)
        XCTAssertTrue(miss.transferRisk?.message.contains("Might not work") == true)
    }

    func testMissedByMoreThanTwoMinutesIsNotKept() {
        XCTAssertTrue(TransferRisks.nearMisses(in: journeys(busDelaySeconds: 180)).isEmpty)
    }

    func testAChangeThatWorksIsNotARisk() {
        // The bus is on time: it arrives at 10:00 + 10 = 10:10 and the train leaves at 10:10 (not missed).
        XCTAssertTrue(TransferRisks.nearMisses(in: journeys(busDelaySeconds: 0)).isEmpty)
    }

    func testAChangeThatWasNeverPlannedIsNotKept() {
        // Planned arrival 10:11 is after the 10:10 departure: late or not, it was never possible.
        XCTAssertTrue(TransferRisks.nearMisses(in: journeys(busDelaySeconds: 0, plannedBusArrival: 11)).isEmpty)
    }
}


final class TripETATests: XCTestCase {
    private func journey(delay: Int? = nil) -> Journey {
        let a = Place(kind: .stop, id: "1", name: "A"), b = Place(kind: .stop, id: "2", name: "B")
        var ride = Leg(origin: a, destination: b, departure: Date(timeIntervalSince1970: 1000),
                       arrival: Date(timeIntervalSince1970: 2000), line: Line(name: "S2", product: .suburban),
                       direction: "Buch")
        ride.arrivalDelay = delay
        return Journey(legs: [ride])
    }
    private let utc = TimeZone(identifier: "UTC")!

    func testBeforeDuringAndAfter() {
        let j = journey()
        XCTAssertEqual(TripETA.message(for: j, now: Date(timeIntervalSince1970: 500), timeZone: utc),
                       "I leave at 0:16 and should be at B around 0:33.")
        XCTAssertEqual(TripETA.message(for: j, now: Date(timeIntervalSince1970: 1500), timeZone: utc),
                       "I'm on the S2 towards Buch and should be at B around 0:33.")
        XCTAssertEqual(TripETA.message(for: j, now: Date(timeIntervalSince1970: 2500), timeZone: utc),
                       "I have arrived at B.")
    }

    func testMentionsALateArrival() {
        let text = TripETA.message(for: journey(delay: 180), now: Date(timeIntervalSince1970: 1500), timeZone: utc)
        XCTAssertTrue(text.contains("(3 min late)"))
    }
}

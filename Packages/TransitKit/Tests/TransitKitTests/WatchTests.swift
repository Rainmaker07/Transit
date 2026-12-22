import XCTest
@testable import TransitKit

final class WatchTests: XCTestCase {
    private let home = Place(kind: .location, id: "home", name: "Home")
    private let a = Place(kind: .stop, id: "1", name: "U Hermannplatz")
    private let b = Place(kind: .stop, id: "2", name: "S+U Alexanderplatz")
    private let c = Place(kind: .stop, id: "3", name: "S Ostkreuz")
    private let office = Place(kind: .location, id: "work", name: "Work")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }

    private func walk(_ from: Place, _ to: Place, _ begin: Double, _ end: Double, metres: Int) -> Leg {
        var leg = Leg(origin: from, destination: to, departure: at(begin), arrival: at(end), walking: true)
        leg.distance = metres
        return leg
    }

    private var journey: Journey {
        Journey(legs: [
            walk(home, a, 0, 5, metres: 400),
            Leg(origin: a, destination: b, departure: at(10), arrival: at(20), line: Line(name: "U8", product: .subway),
                stopovers: [Stopover(stop: a, departure: at(10)), Stopover(stop: c, arrival: at(15), departure: at(15)),
                            Stopover(stop: b, arrival: at(20))]),
            Leg(origin: b, destination: c, departure: at(24), arrival: at(30), line: Line(name: "S5", product: .suburban)),
            walk(c, office, 30, 34, metres: 300),
        ], refreshToken: "token")
    }

    func testStepsFollowTheTrip() {
        let speed = WalkingSpeed(kmh: 4.8) // 400 m take 5 minutes
        let step = { TripStep.current(on: self.journey, speed: speed, at: self.at($0)) }
        guard case let .leave(leg, leave) = step(0) else { return XCTFail("not leaving first") }
        XCTAssertEqual(leg, 1)
        XCTAssertEqual(leave.timeIntervalSince(at(5)), 0, accuracy: 0.01)
        XCTAssertEqual(step(6), .board(leg: 1, at: at(10)))
        XCTAssertEqual(step(12), .ride(leg: 1, until: at(20)))
        XCTAssertEqual(step(21), .board(leg: 2, at: at(24)))
        XCTAssertEqual(step(25), .ride(leg: 2, until: at(30)))
        XCTAssertEqual(step(31), .walk(leg: 3, until: at(34)))
        XCTAssertEqual(step(35), .arrived)
    }

    func testNoLeaveStepWithoutAWalk() {
        let journey = Journey(legs: [Leg(origin: a, destination: b, departure: at(10), arrival: at(20), line: Line(name: "U8"))])
        XCTAssertEqual(TripStep.steps(of: journey, speed: .normal),
                       [.board(leg: 0, at: at(10)), .ride(leg: 0, until: at(20)), .arrived])
    }

    func testStopsLeft() {
        let ride = journey.legs[1]
        XCTAssertEqual(ride.stopsLeft(at: at(11)), 2)
        XCTAssertEqual(ride.stopsLeft(at: at(16)), 1)
        XCTAssertNil(journey.legs[2].stopsLeft(at: at(25)))
    }

    func testStateSurvivesTheWayToTheWatch() throws {
        var state = WatchState()
        state.home = home
        state.work = office
        var stop = a
        stop.lines = [Line(name: "U8")]
        state.recents = [stop, home]
        state.exitPreferences = ["x|end": "exit"]
        state.upcoming = [.init(plan: CommutePlan(name: "To work", from: home, to: office), due: at(60), timing: .arriveBy)]
        state.trip = .init(token: "t", journeyId: "j", destination: "Work", arrival: at(34),
                           hints: [1: "Board at the front"], exits: [2: "Sonntagstr."], phoneAlerts: true)
        let decoded = try JSONDecoder().decode(WatchState.self, from: state.encodedForWatch())
        XCTAssertNil(decoded.recents[0].lines)
        XCTAssertEqual(decoded.recentStops.map(\.id), ["1"])
        XCTAssertEqual(decoded.trip, state.trip)
        XCTAssertEqual(decoded.upcoming, state.upcoming)
        XCTAssertEqual(decoded.exitPreferences, state.exitPreferences)
    }

    func testTooMuchExitDataIsLeftOut() throws {
        var state = WatchState()
        state.home = home
        state.exitEntries = [PlatformExitInfo(stationId: "1", stationName: "U Hermannplatz", lines: ["U8"],
                                               towardsStopId: nil, towardsStopName: "Wittenau", exits: [])]
        XCTAssertEqual(try JSONDecoder().decode(WatchState.self, from: state.encodedForWatch()).exitEntries.count, 1)
        let small = try JSONDecoder().decode(WatchState.self, from: state.encodedForWatch(limit: 10))
        XCTAssertTrue(small.exitEntries.isEmpty)
        XCTAssertEqual(small.home?.id, "home")
    }

    func testRequestsSurviveTheWayToThePhone() throws {
        for request in [WatchRequest.follow(token: "t", walks: nil), .stop(journeyId: "j")] {
            XCTAssertEqual(try JSONDecoder().decode(WatchRequest.self, from: JSONEncoder().encode(request)), request)
        }
    }

    func testNextTrip() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 8))!
        var state = WatchState()
        XCTAssertNil(state.nextTrip(at: morning, calendar: calendar))
        state.home = home
        state.work = office
        XCTAssertEqual(state.nextTrip(at: morning, calendar: calendar)?.to.id, "work")
        XCTAssertEqual(state.nextTrip(at: morning.addingTimeInterval(8 * 3600), calendar: calendar)?.to.id, "home")
        let plan = CommutePlan(name: "Late shift", from: a, to: b)
        state.upcoming = [.init(plan: plan, due: morning.addingTimeInterval(3 * 3600), timing: .arriveBy)]
        XCTAssertEqual(state.nextTrip(at: morning, calendar: calendar)?.title, "Late shift")
        // Long over, or tomorrow: not the one to show.
        XCTAssertEqual(state.nextTrip(at: morning.addingTimeInterval(5 * 3600), calendar: calendar)?.title, "Home")
        XCTAssertEqual(state.nextTrip(at: morning.addingTimeInterval(-20 * 3600), calendar: calendar)?.upcoming, nil)
    }

    func testTripIsOverFiveMinutesAfterArriving() {
        let trip = WatchState.Trip(token: "t", journeyId: "j", destination: "Work", arrival: start)
        XCTAssertFalse(trip.isOver(at: at(4)))
        XCTAssertTrue(trip.isOver(at: at(6)))
    }
}

import XCTest
@testable import TransitKit

final class RoutePreferenceTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func stop(_ name: String) -> Place { Place(kind: .stop, id: name, name: name) }

    private func journey(_ rides: [(String, Product, String, String)], start: TimeInterval = 0, minutes: Double = 20) -> Journey {
        var time = t0.addingTimeInterval(start)
        let legs = rides.map { line, product, from, to -> Leg in
            defer { time = time.addingTimeInterval(minutes * 60 / Double(rides.count)) }
            return Leg(origin: stop(from), destination: stop(to), departure: time,
                       arrival: time.addingTimeInterval(minutes * 60 / Double(rides.count)), line: Line(name: line, product: product))
        }
        return Journey(legs: legs, refreshToken: "j\(start)\(rides.map(\.0).joined())")
    }

    private func taken(_ j: Journey) -> TakenTrip { TakenTrip(journey: j, recordedAt: t0) }

    func testLearnsLinesBetweenTheSamePlaces() {
        let usual = journey([("283", .bus, "A", "S Marienfelde"), ("S2", .suburban, "S Marienfelde", "B")])
        let other = journey([("M11", .bus, "A", "X"), ("U6", .subway, "X", "B")], start: 300)
        let history = [taken(usual), taken(usual), taken(usual)]
        let pref = LearnedRoutes.preference(for: usual, in: history)
        XCTAssertEqual(pref?.sameTrips, 3)
        XCTAssertEqual(pref?.tag, "You usually take this")
        XCTAssertNil(LearnedRoutes.preference(for: other, in: history))
        // Another place pair has nothing to learn from.
        let elsewhere = journey([("283", .bus, "A", "C")])
        XCTAssertNil(LearnedRoutes.preference(for: elsewhere, in: history))
    }

    func testPartialMatchIsRecognised() {
        let usual = journey([("283", .bus, "A", "S Marienfelde"), ("S2", .suburban, "S Marienfelde", "B")])
        let variant = journey([("283", .bus, "A", "S Marienfelde"), ("S25", .suburban, "S Marienfelde", "B")], start: 300)
        let pref = LearnedRoutes.preference(for: variant, in: [taken(usual)])
        XCTAssertEqual(pref?.sameTrips, 0)
        XCTAssertEqual(pref?.matchedRides, 1)
        XCTAssertEqual(pref?.tag, "Part of your usual way")
    }

    func testOrderingByRainAndLearning() {
        let a = journey([("A1", .bus, "A", "B")], start: 0)
        let b = journey([("B1", .bus, "A", "B")], start: 300)
        let c = journey([("C1", .bus, "A", "B")], start: 600)
        let learned = [c.id: LearnedPreference(sameTrips: 3, matchedRides: 1)]
        XCTAssertEqual(JourneyRanking.order([a, b, c], rainMinutes: nil, learned: [:], learnedFirst: true).map(\.id), [a.id, b.id, c.id])
        XCTAssertEqual(JourneyRanking.order([a, b, c], rainMinutes: nil, learned: learned, learnedFirst: true).first?.id, c.id)
        XCTAssertEqual(JourneyRanking.order([a, b, c], rainMinutes: nil, learned: learned, learnedFirst: false).first?.id, a.id)
        // Less rain beats what was taken before.
        let wet = [a.id: 8.0, b.id: 0.0, c.id: 5.0]
        XCTAssertEqual(JourneyRanking.order([a, b, c], rainMinutes: wet, learned: learned, learnedFirst: true).map(\.id), [b.id, c.id, a.id])
        // No rain at all: the order stays.
        let dry = [a.id: 0.0, b.id: 0.0, c.id: 0.0]
        XCTAssertEqual(JourneyRanking.order([a, b, c], rainMinutes: dry, learned: [:], learnedFirst: true).map(\.id), [a.id, b.id, c.id])
    }

    func testWalkingInRain() {
        var walk = Leg(origin: stop("A"), destination: stop("B"), departure: t0, arrival: t0.addingTimeInterval(600), walking: true)
        walk.distance = 700
        let ride = Leg(origin: stop("B"), destination: stop("C"), departure: t0.addingTimeInterval(600),
                       arrival: t0.addingTimeInterval(1200), line: Line(name: "U6", product: .subway))
        let journey = Journey(legs: [walk, ride])
        let forecast = Forecast(steps: [
            .init(end: t0.addingTimeInterval(900), mm: 0.4),
            .init(end: t0.addingTimeInterval(1800), mm: 0.4),
        ])
        // Only the first ten minutes are on foot, and it rains throughout them.
        XCTAssertEqual(JourneyRanking.rainMinutes(journey, forecast: forecast), 10, accuracy: 0.01)
    }
}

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

    private func at(_ hour: Int, _ minute: Int) -> TimeInterval { TimeInterval((hour - 7) * 3600 + minute * 60) }

    func testScreenshotOrder() {
        // As seen: six connections, two taken before and one with a cancelled ride.
        let lines: (Int) -> [(String, Product, String, String)] = { count in
            (0..<count).map { ("L\($0)", Product.bus, "S\($0)", "S\($0 + 1)") }
        }
        let j48 = journey(lines(3), start: at(7, 8), minutes: 48)
        let j45 = journey(lines(3).map { ($0.0 + "x", $0.1, $0.2, $0.3) }, start: at(7, 1), minutes: 45)
        var j42 = journey(lines(4), start: at(7, 8), minutes: 42)
        j42.legs[2].cancelled = true
        let j49 = journey(lines(3).map { ($0.0 + "y", $0.1, $0.2, $0.3) }, start: at(7, 1), minutes: 49)
        let j47 = journey(lines(2), start: at(7, 15), minutes: 47)
        let j44 = journey(lines(3).map { ($0.0 + "z", $0.1, $0.2, $0.3) }, start: at(7, 8), minutes: 44)
        let learned = [j48.id: LearnedPreference(sameTrips: 1, matchedRides: 3),
                       j47.id: LearnedPreference(sameTrips: 1, matchedRides: 2),
                       j42.id: LearnedPreference(sameTrips: 0, matchedRides: 1)]
        let all = [j48, j45, j42, j49, j47, j44]
        let order = JourneyRanking.order(all, learned: learned).map(\.id)
        XCTAssertEqual(order, [j45.id, j44.id, j49.id, j48.id, j47.id, j42.id])

        let scores = JourneyRanking.scores(all, learned: learned)
        XCTAssertEqual(scores[j45.id]!.total, 24, accuracy: 0.01)          // 0 + 45 × 0.4 + 2 × 3
        XCTAssertEqual(scores[j48.id]!.total, 32.2, accuracy: 0.01)        // 10 + 19.2 + 6 − 3
        XCTAssertEqual(scores[j47.id]!.learned, -3)
        XCTAssertEqual(scores[j42.id]!.learned, -1)
        XCTAssertTrue(scores[j42.id]!.cancelled)
        // Without learning, the ones taken before get no credit.
        XCTAssertEqual(JourneyRanking.scores(all, learned: learned, learnedFirst: false)[j48.id]!.learned, 0)
    }

    func testTookBeforeOnlySettlesCloseCalls() {
        let soon = journey([("A1", .bus, "A", "B")], start: 0)
        let near = journey([("B1", .bus, "A", "B")], start: 2 * 60)
        let far = journey([("C1", .bus, "A", "B")], start: 5 * 60)
        let usual = LearnedPreference(sameTrips: 2, matchedRides: 1)
        XCTAssertEqual(JourneyRanking.order([soon, near], learned: [near.id: usual]).first?.id, near.id)
        XCTAssertEqual(JourneyRanking.order([soon, far], learned: [far.id: usual]).first?.id, soon.id)
    }

    func testRainMovesADrierConnectionAheadOnlyALittle() {
        let wet = journey([("A1", .bus, "A", "B")], start: 0)
        let dryLittleLater = journey([("B1", .bus, "A", "B")], start: 5 * 60)
        let dryMuchLater = journey([("C1", .bus, "A", "B")], start: 10 * 60)
        // 10 minutes in rain cost 7.5: worth arriving 5 minutes later, not 10.
        let rain = [wet.id: 10.0, dryLittleLater.id: 0, dryMuchLater.id: 0]
        let order = JourneyRanking.order([wet, dryLittleLater, dryMuchLater], weatherMinutes: rain).map(\.id)
        XCTAssertEqual(order, [dryLittleLater.id, wet.id, dryMuchLater.id])
    }

    func testFewerChangesAndShorterTripsHelpSlightly() {
        // Same arrival: one change fewer wins.
        let two = journey([("A1", .bus, "A", "X"), ("A2", .bus, "X", "B")], start: 0)
        let one = journey([("B1", .bus, "A", "B")], start: 0)
        XCTAssertEqual(JourneyRanking.order([two, one]).first?.id, one.id)
        // Same arrival, leaving later: the shorter trip wins.
        let long = journey([("C1", .bus, "A", "B")], start: 0, minutes: 40)
        let short = journey([("D1", .bus, "A", "B")], start: 10 * 60, minutes: 30)
        XCTAssertEqual(JourneyRanking.order([long, short]).first?.id, short.id)
        // But a change isn't worth arriving 5 minutes later.
        let later = journey([("E1", .bus, "A", "B")], start: 5 * 60)
        XCTAssertEqual(JourneyRanking.order([two, later]).first?.id, two.id)
    }

    func testArriveByPutsTheLatestDepartureFirst() {
        let early = journey([("A1", .bus, "A", "B")], start: 0)
        let late = journey([("B1", .bus, "A", "B")], start: 15 * 60)
        XCTAssertEqual(JourneyRanking.order([early, late], arriveBy: true).first?.id, late.id)
        XCTAssertEqual(JourneyRanking.order([early, late]).first?.id, early.id)
    }

    func testWalkingCountsFromTimesOrDistance() {
        var walk = Leg(origin: stop("A"), destination: stop("B"), departure: t0, arrival: t0.addingTimeInterval(600), walking: true)
        var timeless = Leg(origin: stop("B"), destination: stop("C"), walking: true)
        timeless.distance = 400
        walk.distance = 700
        XCTAssertEqual(JourneyRanking.walkingMinutes(Journey(legs: [walk, timeless])), 15, accuracy: 0.01)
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

final class SearchFilterExpiryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let via = Place(kind: .stop, id: "900000100", name: "S+U Alexanderplatz")

    private func filtered() -> ConnectionPreferences {
        ConnectionPreferences(via: via, avoid: [.bus], maxTransfers: 1, transferBuffer: 2, stepFree: true, bike: true,
                              preferredLines: ["U8"], rainAware: true)
    }

    func testFiltersLastAnHour() {
        let kept = filtered().expiringSearchFilters(setAt: start, now: start.addingTimeInterval(59 * 60))
        XCTAssertEqual(kept, filtered())
    }

    func testFiltersClearAfterAnHour() {
        let cleared = filtered().expiringSearchFilters(setAt: start, now: start.addingTimeInterval(61 * 60))
        XCTAssertNil(cleared.via)
        XCTAssertTrue(cleared.avoid.isEmpty)
        XCTAssertNil(cleared.maxTransfers)
        XCTAssertFalse(cleared.bike)
        XCTAssertFalse(cleared.hasSearchFilters)
    }

    func testWhatDescribesTheTravellerStays() {
        let cleared = filtered().expiringSearchFilters(setAt: start, now: start.addingTimeInterval(3 * 3600))
        XCTAssertTrue(cleared.stepFree)
        XCTAssertEqual(cleared.transferBuffer, 2)
        XCTAssertEqual(cleared.preferredLines, ["U8"])
        XCTAssertTrue(cleared.avoidsRain)
    }

    func testFiltersWithoutAKnownTimeClear() {
        XCTAssertFalse(filtered().expiringSearchFilters(setAt: nil, now: start).hasSearchFilters)
    }

    func testNothingToClearChangesNothing() {
        let plain = ConnectionPreferences(stepFree: true)
        XCTAssertEqual(plain.expiringSearchFilters(setAt: nil, now: start), plain)
        XCTAssertTrue(plain.sameSearchFilters(as: ConnectionPreferences()))
        XCTAssertFalse(filtered().sameSearchFilters(as: plain))
    }
}

final class RequiredLineTests: XCTestCase {
    private let a = Place(kind: .stop, id: "1", name: "A")
    private let b = Place(kind: .stop, id: "2", name: "B")
    private let c = Place(kind: .stop, id: "3", name: "C")

    private func journey(_ lines: [String]) -> Journey {
        var legs: [Leg] = []
        for (index, name) in lines.enumerated() {
            legs.append(Leg(origin: index == 0 ? a : b, destination: index == lines.count - 1 ? c : b,
                            line: Line(name: name, product: .suburban)))
        }
        return Journey(legs: legs)
    }

    func testNoRequiredLineAcceptsEverything() {
        XCTAssertTrue(ConnectionPreferences().usesRequiredLines(journey(["S1"])))
        XCTAssertTrue(ConnectionPreferences(requiredLines: []).usesRequiredLines(journey(["S1"])))
    }

    func testTheLineMustBeRidden() {
        let prefs = ConnectionPreferences(requiredLines: ["S5"])
        XCTAssertTrue(prefs.usesRequiredLines(journey(["U2", "S5"])))
        XCTAssertFalse(prefs.usesRequiredLines(journey(["S3", "U2"])))
    }

    func testSpacesAndCaseDontMatterAndAllLinesAreNeeded() {
        let prefs = ConnectionPreferences(requiredLines: ["s 5", "m41"])
        XCTAssertTrue(prefs.usesRequiredLines(journey(["S5", "M41"])))
        XCTAssertFalse(prefs.usesRequiredLines(journey(["S5"])))
    }

    func testItIsAFilterOfOneSearch() {
        let prefs = ConnectionPreferences(stepFree: true, requiredLines: ["S5"])
        XCTAssertTrue(prefs.hasSearchFilters)
        XCTAssertFalse(prefs.sameSearchFilters(as: ConnectionPreferences(stepFree: true)))
        let cleared = prefs.expiringSearchFilters(setAt: nil)
        XCTAssertTrue(cleared.mustUse.isEmpty)
        XCTAssertTrue(cleared.stepFree)
    }

    func testTextOfTheLines() {
        XCTAssertEqual(ConnectionPreferences(requiredLines: ["S5"]).requiredLinesText, "S5")
        XCTAssertEqual(ConnectionPreferences(requiredLines: ["S5", "M41", "100"]).requiredLinesText, "S5, M41 and 100")
    }

    func testOldSavedPreferencesStillDecode() throws {
        let old = Data(#"{"avoid":[],"transferBuffer":0,"stepFree":false,"bike":false,"preferredLines":[]}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(ConnectionPreferences.self, from: old).mustUse.isEmpty)
    }
}

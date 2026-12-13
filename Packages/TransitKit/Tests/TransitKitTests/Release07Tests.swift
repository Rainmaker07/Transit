import XCTest
@testable import TransitKit

final class PlatformWalkTests: XCTestCase {
    private func platform(ends: [Coordinate]? = nil) -> PlatformExitInfo {
        PlatformExitInfo(stationId: "1", stationName: "Hermannplatz", lines: ["U8"], towardsStopId: nil,
                         towardsStopName: "Boddinstr.",
                         exits: [PlatformExit(id: "a", name: "Karl-Marx-Str.", position: 0.9, kind: .stairs),
                                 PlatformExit(id: "b", name: "Lift", position: 0.5, kind: .elevator)],
                         ends: ends)
    }

    func testLengthFromEndsOrMode() {
        XCTAssertEqual(PlatformWalk.length(of: platform(), product: .subway), 110)
        XCTAssertEqual(PlatformWalk.length(of: platform(), product: .suburban), 160)
        let measured = platform(ends: [Coordinate(latitude: 52.4870, longitude: 13.4245),
                                       Coordinate(latitude: 52.4880, longitude: 13.4245)])
        XCTAssertEqual(PlatformWalk.length(of: measured, product: .subway), 110.5, accuracy: 1)
    }

    func testWalkFromAdvisedDoorsAndFromTheMiddle() {
        let info = platform()
        let options = BoardingAdvisor.options(for: info, towardsReference: true)
        let advice = LegBoardingAdvice(legIndex: 0, platform: info, travelsTowardsReference: true,
                                       options: options, recommended: options.first { $0.exit.id == "a" }, reason: nil)
        let walk = PlatformWalk.walk(for: advice, product: .subway, speed: WalkingSpeed(kmh: 3.6))!
        // Half a car (110 m / 6 / 2 ≈ 9 m) at 1 m/s plus 20 s of stairs.
        XCTAssertEqual(walk.duration, 29.2, accuracy: 0.5)
        // From the middle: 0.4 × 110 m = 44 m plus the stairs.
        XCTAssertEqual(walk.fromMiddle, 64, accuracy: 0.5)
        XCTAssertGreaterThan(walk.savedAgainstMiddle, 30)
        XCTAssertEqual(walk.minutes, 1)
    }

    func testPlatformTimeMakesAChangeTight() {
        let a = Place(kind: .stop, id: "1", name: "A"), b = Place(kind: .stop, id: "2", name: "B"),
            c = Place(kind: .stop, id: "3", name: "C")
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let journey = Journey(legs: [
            Leg(origin: a, destination: b, departure: t, arrival: t.addingTimeInterval(600), line: Line(name: "U8", product: .subway)),
            Leg(origin: b, destination: c, departure: t.addingTimeInterval(660), arrival: t.addingTimeInterval(1200),
                line: Line(name: "U7", product: .subway)),
        ])
        XCTAssertTrue(ChangeCheck.tightChanges(in: journey, speed: .normal).isEmpty)
        XCTAssertEqual(ChangeCheck.tightChanges(in: journey, speed: .normal, platformTime: [0: 90]).first?.nextLegIndex, 1)
    }
}

final class OSMFixTests: XCTestCase {
    func testDifferencesAndNote() {
        let original = PlatformExitInfo(id: "p", stationId: "1", stationName: "Hermannplatz", lines: ["U8"],
                                        towardsStopId: nil, towardsStopName: "Boddinstr.",
                                        exits: [PlatformExit(id: "a", name: "North", position: 0.2),
                                                PlatformExit(id: "b", name: "South", position: 0.8)],
                                        center: Coordinate(latitude: 52.487, longitude: 13.424),
                                        source: "OpenStreetMap")
        var corrected = original
        corrected.exits = [PlatformExit(id: "a", name: "North", position: 0.45, kind: .escalator),
                           PlatformExit(id: "c", name: "Lift", position: 0.5, kind: .elevator)]
        let notes = OSMFix.differences(original: original, corrected: corrected)
        XCTAssertTrue(notes.contains { $0.contains("\"South\"") && $0.contains("isn't there") })
        XCTAssertTrue(notes.contains { $0.contains("an escalator, not stairs") })
        XCTAssertTrue(notes.contains { $0.contains("45%") && $0.contains("not 20%") })
        XCTAssertTrue(notes.contains { $0.hasPrefix("Missing exit: \"Lift\"") })
        XCTAssertTrue(OSMFix.isFromOpenStreetMap(original))

        let text = OSMFix.noteText(platform: original, notes: notes)
        XCTAssertTrue(text.hasPrefix("Platform exits at Hermannplatz (U8):\n- "))
        XCTAssertEqual(OSMFix.noteURL(at: original.center).absoluteString,
                       "https://www.openstreetmap.org/note/new?lat=52.487000&lon=13.424000#map=19/52.487000/13.424000")
    }

    func testSuggestedAfterSeveralCorrections() {
        var corrections = ExitCorrections(platformId: "p")
        let note = OSMFix.preferenceNote(chosen: PlatformExit(name: "North", position: 0.1),
                                         advised: PlatformExit(name: "South", position: 0.9), onward: "line:U7")
        XCTAssertEqual(note, "\"North\" is the better exit to change to the U7, not \"South\".")
        corrections.add([note])
        corrections.add([note])
        XCTAssertFalse(corrections.isWorthSuggesting)
        corrections.add([note])
        XCTAssertTrue(corrections.isWorthSuggesting)
        XCTAssertEqual(corrections.notes, [note])
        corrections.handled = true
        XCTAssertFalse(corrections.isWorthSuggesting)
    }
}

final class LearningTests: XCTestCase {
    private let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    /// A trip on the U8 from Hermannplatz at the given day of December 2026 and time.
    private func trip(day: Int, hour: Int, minute: Int, delay: Int? = nil, cancelled: Bool = false) -> TakenTrip {
        let date = berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        let a = Place(kind: .stop, id: "900078101", name: "U Hermannplatz",
                      coordinate: Coordinate(latitude: 52.4867, longitude: 13.4246))
        let b = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz",
                      coordinate: Coordinate(latitude: 52.5216, longitude: 13.4122))
        var leg = Leg(origin: a, destination: b, departure: date, arrival: date.addingTimeInterval(14 * 60),
                      line: Line(name: "U8", product: .subway), direction: "S+U Wittenau")
        leg.arrivalDelay = delay
        leg.cancelled = cancelled
        return TakenTrip(journey: Journey(legs: [leg]), recordedAt: date)
    }

    func testUsualTripFromThreeSimilarMornings() {
        // 7–9 December 2026 are Monday to Wednesday.
        let trips = [trip(day: 7, hour: 7, minute: 45), trip(day: 8, hour: 7, minute: 50), trip(day: 9, hour: 7, minute: 44),
                     trip(day: 9, hour: 18, minute: 10)]
        let usual = UsualTrips.find(in: trips, calendar: berlin)
        XCTAssertEqual(usual.count, 1)
        XCTAssertEqual(usual[0].time, "07:45")
        XCTAssertEqual(usual[0].lineName, "U8")
        XCTAssertEqual(usual[0].destinationId, "900100003")

        let thursday = berlin.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 7, minute: 0))!
        let due = UsualTrips.due(usual, at: thursday, calendar: berlin)
        XCTAssertEqual(due?.trip.id, usual[0].id)
        let saturday = berlin.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 7, minute: 0))!
        XCTAssertNil(UsualTrips.due(usual, at: saturday, calendar: berlin))

        var late = Departure(tripId: "t", plannedWhen: due!.at, direction: "S+U Wittenau", line: Line(name: "U8", product: .subway))
        late.delay = 120
        let other = Departure(tripId: "o", plannedWhen: due!.at, direction: "Hermannstr.", line: Line(name: "U8", product: .subway))
        let match = UsualTrips.match(usual[0], at: due!.at, in: [other, late])
        XCTAssertEqual(match?.tripId, "t")
        XCTAssertEqual(UsualTrips.status(of: match!), "2 min late")
    }

    func testReliabilityPerLine() {
        let trips = [trip(day: 7, hour: 8, minute: 0, delay: 0), trip(day: 8, hour: 8, minute: 0, delay: 60),
                     trip(day: 9, hour: 8, minute: 0, delay: 420), trip(day: 10, hour: 8, minute: 0, cancelled: true),
                     trip(day: 11, hour: 8, minute: 0)]
        let lines = LineReliability.of(trips)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].rides, 4)
        XCTAssertEqual(lines[0].onTime, 2)
        XCTAssertEqual(lines[0].cancelled, 1)
        XCTAssertEqual(lines[0].summary, "50% on time · on average 3 min late · 1 cancelled")
    }

    func testCarbonAndExport() {
        let trips = [trip(day: 7, hour: 8, minute: 0, delay: 120)]
        XCTAssertNotNil(trips[0].legs[0].rideDistance)
        let total = CarbonSavings.total(trips)
        XCTAssertGreaterThan(total.kilometres, 3.5)
        XCTAssertEqual(total.savedKg, total.kilometres * (166 - 55) / 1000, accuracy: 0.001)

        let csv = HistoryExport.csv(trips)
        let rows = csv.split(separator: "\n")
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[1].contains(",ride,U8,U-Bahn,"))
        XCTAssertTrue(rows[1].contains("S+U Alexanderplatz"))
        XCTAssertTrue(rows[1].contains(",2,,"))
    }

    func testOldTripsStillDecode() throws {
        let json = """
        [{"id":"7E6F8C3A-1B2C-4D5E-8F90-123456789ABC","journeyId":"j","departure":0,"recordedAt":0,
          "origin":"A","destination":"B","legs":[{"lineName":"U8","product":"subway","origin":"A","destination":"B",
          "walking":false,"departure":0,"arrival":600}]}]
        """
        let trips = try JSONDecoder().decode([TakenTrip].self, from: Data(json.utf8))
        XCTAssertNil(trips[0].legs[0].rideDistance)
        // Ten minutes on the U-Bahn at about 30 km/h.
        XCTAssertEqual(CarbonSavings.metres(of: trips[0].legs[0])!, 5000, accuracy: 1)
    }
}

final class NetworkAndPushTests: XCTestCase {
    func testNetworkDecodesAndFindsStations() throws {
        let json = """
        {"attribution":"© OpenStreetMap contributors","lines":[{"name":"U8","product":"subway",
          "paths":[[[52.52,13.41],[52.51,13.42]]]}],
         "stations":[{"name":"Alexanderplatz","lat":52.52,"lon":13.41,"lines":["U8"]},
                     {"name":"Jannowitzbrücke","lat":52.51,"lon":13.42,"lines":["U8"]}]}
        """
        let map = try NetworkMap.load(from: Data(json.utf8))
        XCTAssertEqual(map.lines[0].paths[0].count, 2)
        XCTAssertEqual(map.station(near: Coordinate(latitude: 52.5201, longitude: 13.4101), within: 100)?.name, "Alexanderplatz")
        XCTAssertNil(map.station(near: Coordinate(latitude: 52.5201, longitude: 13.4101), within: 100, products: [.tram]))
        XCTAssertEqual(map.search("janno").map(\.name), ["Jannowitzbrücke"])
        let projection = CityProjection(origin: Coordinate(latitude: 52.52, longitude: 13.41))
        let p = projection.point(Coordinate(latitude: 52.51, longitude: 13.42))
        XCTAssertGreaterThan(p.x, 600)
        XCTAssertGreaterThan(p.y, 1000)
        let back = projection.coordinate(x: p.x, y: p.y)
        XCTAssertEqual(back.latitude, 52.51, accuracy: 1e-9)
        XCTAssertTrue(NetworkMap(lines: [], stations: []).isEmpty)
    }

    func testPushProtocol() throws {
        XCTAssertEqual(PushProtocol.hex(Data([0x0a, 0xff])), "0aff")
        XCTAssertEqual(PushProtocol.baseURL("push.example.org/")?.absoluteString, "https://push.example.org")
        XCTAssertNil(PushProtocol.baseURL("http://push.example.org"))
        XCTAssertNotNil(PushProtocol.baseURL("http://192.168.1.20:8787"))
        XCTAssertNil(PushProtocol.baseURL(""))
        XCTAssertTrue(PushProtocol.explain(registrationError: "no valid aps-environment entitlement string found")
            .contains("paid Apple developer account"))

        let a = Place(kind: .stop, id: "1", name: "A"), b = Place(kind: .stop, id: "2", name: "B")
        let journey = Journey(legs: [Leg(origin: a, destination: b, departure: .now, arrival: .now.addingTimeInterval(600),
                                         line: Line(name: "U8", product: .subway))], refreshToken: "token")
        let watch = try XCTUnwrap(PushProtocol.Watch(journey: journey, token: "abc", kind: .trip, title: "Trip"))
        XCTAssertEqual(watch.id, PushProtocol.Watch.id(for: journey, kind: .trip))
        XCTAssertNotEqual(watch.id, PushProtocol.Watch.id(for: journey, kind: .commute))
        XCTAssertEqual(watch.destination, "B")
        let encoded = String(decoding: try PushProtocol.encoder().encode(watch), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"refreshToken\":\"token\""))
        XCTAssertNil(PushProtocol.Watch(journey: Journey(legs: []), token: "abc", kind: .trip, title: ""))
    }

    func testWalkLimitInMessage() {
        XCTAssertEqual(BVGError.noStopNear("Gartenweg 1", metres: 500).errorDescription,
                       "There's no stop within 500 m of Gartenweg 1. Pick a stop instead, or allow a longer walk in Settings › Walking.")
        XCTAssertTrue(BVGError.noStopNear("X", metres: 3000).errorDescription!.contains("within 3 km"))
    }
}

final class StopPointTests: XCTestCase {
    private let index = StopPositionIndex(positions: [
        StopPosition(name: "Hermannplatz", coordinate: Coordinate(latitude: 52.4870, longitude: 13.4240), label: "A",
                     lines: ["M41": ["Karl-Marx-Str./Werbellinstr."], "171": ["Sonnenallee"]]),
        StopPosition(name: "Hermannplatz", coordinate: Coordinate(latitude: 52.4868, longitude: 13.4252), label: "B",
                     lines: ["M41": ["Kottbusser Tor"]], tramLines: []),
        StopPosition(name: "Rathaus Steglitz", coordinate: Coordinate(latitude: 52.4565, longitude: 13.3210), label: "3",
                     lines: ["186": ["Kieler Str."]]),
        StopPosition(name: "Rathaus Steglitz", coordinate: Coordinate(latitude: 52.4560, longitude: 13.3220), label: "4",
                     lines: ["186": ["Carmerplatz"]]),
    ])

    private func place(_ name: String, _ lat: Double, _ lon: Double) -> Place {
        Place(kind: .stop, id: name, name: name, coordinate: Coordinate(latitude: lat, longitude: lon))
    }

    func testBoardingPointByNextStop() {
        let origin = place("U Hermannplatz", 52.4869, 13.4245)
        let next = place("Kottbusser Tor", 52.499, 13.418)
        let leg = Leg(origin: origin, destination: next, line: Line(name: "M41", product: .bus),
                      stopovers: [Stopover(stop: origin), Stopover(stop: next)])
        let point = index.boarding(for: leg)
        XCTAssertEqual(point?.position.label, "B")
        XCTAssertEqual(point?.others, 1)
        XCTAssertEqual(point?.summary, "Stop B")
        // The U-Bahn has platforms, not stopping points.
        XCTAssertNil(index.boarding(for: Leg(origin: origin, destination: next, line: Line(name: "U8", product: .subway))))
    }

    func testStreetInBracketsAndArrivalPoint() {
        XCTAssertEqual(StopPositionIndex.street(in: "S+U Rathaus Steglitz [Schloßstr.]"), "Schloßstr.")
        XCTAssertNil(StopPositionIndex.street(in: "U Hermannplatz"))
        let before = place("Carmerplatz", 52.452, 13.325)
        let steglitz = place("S+U Rathaus Steglitz [Schloßstr.]", 52.4563, 13.3215)
        let leg = Leg(origin: before, destination: steglitz, line: Line(name: "186", product: .bus),
                      stopovers: [Stopover(stop: before), Stopover(stop: steglitz)])
        // The point towards Carmerplatz is the other direction.
        XCTAssertEqual(index.alighting(for: leg)?.position.label, "3")
        XCTAssertEqual(index.alighting(for: leg)?.summary, "Stop 3 · Schloßstr.")
    }

    func testChangeToADifferentStopPoint() {
        let a = place("Somewhere", 52.48, 13.43)
        let hermann = place("U Hermannplatz", 52.4869, 13.4245)
        let next = place("Kottbusser Tor", 52.499, 13.418)
        let journey = Journey(legs: [
            Leg(origin: a, destination: hermann, departure: .now, arrival: .now.addingTimeInterval(300),
                line: Line(name: "U7", product: .subway)),
            Leg(origin: hermann, destination: next, departure: .now.addingTimeInterval(600), arrival: .now.addingTimeInterval(1200),
                line: Line(name: "M41", product: .bus), stopovers: [Stopover(stop: hermann), Stopover(stop: next)]),
        ])
        let changes = StopChange.changes(in: journey, index: index)
        let change = changes[1]
        XCTAssertNotNil(change)
        XCTAssertEqual(change?.to.position.label, "B")
        XCTAssertEqual(change?.direction, "east")
        XCTAssertGreaterThan(change!.metres, 25)
    }

    func testStopoverDelayAndOccupancy() throws {
        let json = """
        {"stop":{"type":"stop","id":"1","name":"Kieler Str."},"arrival":"2026-12-12T21:41:00+01:00",
         "plannedArrival":"2026-12-12T21:39:00+01:00","arrivalDelay":120,"departureDelay":null,"loadFactor":"high"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let stopover = try decoder.decode(Stopover.self, from: Data(json.utf8))
        XCTAssertEqual(stopover.delay, 120)
        XCTAssertEqual(Occupancy(loadFactor: stopover.loadFactor), .high)
        XCTAssertEqual(Occupancy(loadFactor: "low-to-medium")?.label, "Seats free")
        XCTAssertNil(Occupancy(loadFactor: nil))
        var leg = Leg(origin: stopover.stop, destination: stopover.stop, line: Line(name: "186", product: .bus),
                      stopovers: [stopover, stopover])
        leg.loadFactor = "low-to-medium"
        XCTAssertEqual(leg.occupancy, .high)
    }
}

final class RoadSideTests: XCTestCase {
    private let stop = Coordinate(latitude: 52.5, longitude: 13.4)
    /// The bus drives north.
    private let next = Coordinate(latitude: 52.51, longitude: 13.4)

    func testSameSideWhenOnTheEastKerb() {
        // North-driving buses stop on the east kerb; 20 m east of it is the same side.
        let side = RoadSide.describe(stop: stop, next: next, approach: Coordinate(latitude: 52.5, longitude: 13.4003))
        XCTAssertEqual(side?.acrossRoad, false)
        // Facing west towards the stop, north is on the right.
        XCTAssertEqual(side?.driveOff, .right)
    }

    func testAcrossWhenOnTheWestSide() {
        let side = RoadSide.describe(stop: stop, next: next, approach: Coordinate(latitude: 52.5, longitude: 13.3997))
        XCTAssertEqual(side?.acrossRoad, true)
        XCTAssertEqual(side?.driveOff, .left)
        XCTAssertEqual(side?.headline, "Across the road")
        XCTAssertEqual(side?.detail, "The bus drives off to your left.")
    }

    func testWalkingAlongTheRoad() {
        let side = RoadSide.describe(stop: stop, next: next, approach: Coordinate(latitude: 52.4995, longitude: 13.4))
        XCTAssertEqual(side?.driveOff, .ahead)
        let back = RoadSide.describe(stop: stop, next: next, approach: Coordinate(latitude: 52.5005, longitude: 13.4))
        XCTAssertEqual(back?.driveOff, .behind)
    }

    func testNoAnswerWhenAlreadyThere() {
        XCTAssertNil(RoadSide.describe(stop: stop, next: next, approach: Coordinate(latitude: 52.500001, longitude: 13.4)))
    }
}

final class BusTransferExitTests: XCTestCase {
    func testChoosesTheExitNearestTheBusStop() throws {
        let station = Place(kind: .stop, id: "900001", name: "S Test")
        let before = Place(kind: .stop, id: "900000", name: "S Davor")
        let platform = PlatformExitInfo(
            id: "t-s2", stationId: "900001", stationName: "S Test", lines: ["S2"],
            towardsStopId: "900002", towardsStopName: "S Danach",
            exits: [
                PlatformExit(id: "north", name: "North", position: 0.1, kind: .stairs,
                             coordinate: Coordinate(latitude: 52.4900, longitude: 13.3700)),
                PlatformExit(id: "south", name: "South", position: 0.9, kind: .stairs,
                             coordinate: Coordinate(latitude: 52.4880, longitude: 13.3700)),
            ])
        let busStop = Place(kind: .stop, id: "bus", name: "S Test (Bus)",
                            coordinate: Coordinate(latitude: 52.48795, longitude: 13.3701))
        let ride = Leg(origin: before, destination: station, line: Line(name: "S2", product: .suburban),
                       stopovers: [Stopover(stop: before), Stopover(stop: station)])
        let walk = Leg(origin: station, destination: busStop, walking: true)
        let bus = Leg(origin: busStop, destination: before, line: Line(name: "M19", product: .bus))
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: [ride, walk, bus], database: ExitDatabase(platforms: [platform])))
        XCTAssertEqual(advice.recommended?.exit.id, "south")
        XCTAssertEqual(advice.reason, .transfer(line: "M19"))
    }
}

final class OfflineCacheTests: XCTestCase {
    private func cache() -> OfflineCache {
        OfflineCache(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("flink-cache-\(UUID().uuidString)", isDirectory: true))
    }

    func testStoresAndLoadsWhatWasSaved() throws {
        let cache = cache()
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        cache.store(Data("hello".utf8), key: "https://x/journeys?a=1", now: when)
        let loaded = try XCTUnwrap(cache.load(key: "https://x/journeys?a=1"))
        XCTAssertEqual(String(data: loaded.data, encoding: .utf8), "hello")
        XCTAssertEqual(loaded.saved.timeIntervalSince1970, when.timeIntervalSince1970, accuracy: 1)
        XCTAssertNil(cache.load(key: "https://x/journeys?a=2"))
    }

    func testOnlySearchesAndBoardsAreKept() {
        XCTAssertTrue(OfflineCache.isCacheable(path: "/journeys"))
        XCTAssertTrue(OfflineCache.isCacheable(path: "/stops/900100003/departures"))
        XCTAssertFalse(OfflineCache.isCacheable(path: "/journeys/abc123"))
        XCTAssertFalse(OfflineCache.isCacheable(path: "/radar"))
    }

    func testOnlyMissingConnectionCountsAsOffline() {
        XCTAssertTrue(OfflineCache.isOffline(URLError(.notConnectedToInternet)))
        XCTAssertTrue(OfflineCache.isOffline(URLError(.timedOut)))
        XCTAssertFalse(OfflineCache.isOffline(URLError(.badServerResponse)))
        XCTAssertFalse(OfflineCache.isOffline(BVGError.badURL))
    }

    func testNamesAreStableAndDifferent() {
        XCTAssertEqual(OfflineCache.name(for: "a"), OfflineCache.name(for: "a"))
        XCTAssertNotEqual(OfflineCache.name(for: "a"), OfflineCache.name(for: "b"))
    }

    func testKeepsOnlyTheNewest() throws {
        let cache = cache()
        for i in 0..<5 { cache.store(Data("\(i)".utf8), key: "k\(i)", now: Date(timeIntervalSince1970: Double(1000 + i))) }
        cache.prune(keeping: 2)
        XCTAssertNil(cache.load(key: "k0"))
        XCTAssertNotNil(cache.load(key: "k4"))
        XCTAssertNotNil(cache.load(key: "k3"))
    }
}

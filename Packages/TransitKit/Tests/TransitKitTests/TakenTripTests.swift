import XCTest
@testable import TransitKit

final class TakenTripTests: XCTestCase {
    private let home = Place(kind: .location, id: "", name: "Home")
    private let a = Place(kind: .stop, id: "1", name: "Sonnenscheinpfad")
    private let b = Place(kind: .stop, id: "2", name: "S Marienfelde")
    private let c = Place(kind: .stop, id: "3", name: "S+U Potsdamer Platz")

    private func trip(_ departure: Date, bus: String = "283", train: String = "S2") -> TakenTrip {
        let legs = [
            Leg(origin: home, destination: a, departure: departure, arrival: departure.addingTimeInterval(240), walking: true),
            Leg(origin: a, destination: b, departure: departure.addingTimeInterval(240), arrival: departure.addingTimeInterval(360),
                line: Line(name: bus, product: .bus)),
            Leg(origin: b, destination: c, departure: departure.addingTimeInterval(660), arrival: departure.addingTimeInterval(1560),
                line: Line(name: train, product: .suburban)),
        ]
        return TakenTrip(journey: Journey(legs: legs), recordedAt: departure)
    }

    func testRecordsRidesAndRoute() {
        let t = trip(Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(t.legs.count, 3)
        XCTAssertEqual(t.rides.map(\.lineName), ["283", "S2"])
        XCTAssertEqual(t.routeName, "Sonnenscheinpfad → S+U Potsdamer Platz")
        XCTAssertEqual(t.duration, 1560)
        XCTAssertEqual(t.rides[1].product, .suburban)
    }

    func testEditedTripIsNoLongerTheRecordedJourney() {
        var t = trip(Date(timeIntervalSince1970: 1_800_000_000))
        let original = t.journeyId
        t.legs[1].destination = "Somewhere else"
        t.refreshSummary()
        XCTAssertEqual(t.edited, true)
        XCTAssertNotEqual(t.journeyId, original)
        t.refreshSummary()
        XCTAssertEqual(t.journeyId, "edited:" + original)
    }

    func testStationsAreSortedByVisitsAndCarryTheirLines() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let progress = TravelProgress(trips: [trip(t0), trip(t0.addingTimeInterval(86_400), bus: "M11")], map: nil)
        let stations = progress.all.stations
        // Visited twice (both trips start the bus ride here) before the stations visited once.
        XCTAssertEqual(stations.first?.stopped, stations.map(\.stopped).max())
        XCTAssertEqual(stations.map(\.stopped), stations.map(\.stopped).sorted(by: >))
        let stop = stations.first { $0.name == "Sonnenscheinpfad" }
        XCTAssertEqual(stop?.stopped, 2)
        XCTAssertEqual(Set(stop?.lines.map(\.name) ?? []), ["283", "M11"])
        // Only lines ridden through a station: the S2 started at S Marienfelde, not at Sonnenscheinpfad.
        XCTAssertEqual(stations.first { $0.name == "S Marienfelde" }.map { Set($0.lines.map(\.name)) }, ["283", "M11", "S2"])
    }

    func testTripsAreSettledOnlyAfterTheyEndAndWithinTheWindow() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var t = trip(t0)
        t.legs[1].tripId = "1|abc"
        XCTAssertFalse(t.needsSettling(at: t0))
        XCTAssertTrue(t.needsSettling(at: t0.addingTimeInterval(3600)))
        XCTAssertFalse(t.isPastSettleWindow(at: t0.addingTimeInterval(3600)))
        XCTAssertTrue(t.isPastSettleWindow(at: t0.addingTimeInterval(12 * 3600)))
        t.delaysSettled = true
        XCTAssertFalse(t.needsSettling(at: t0.addingTimeInterval(3600)))
        var edited = trip(t0); edited.legs[1].tripId = "1|abc"; edited.edited = true
        XCTAssertFalse(edited.needsSettling(at: t0.addingTimeInterval(3600)))
    }

    func testStats() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let trips = [trip(now), trip(now.addingTimeInterval(-3600)), trip(now.addingTimeInterval(-7200), bus: "M11")]
        let stats = TripStats(trips: trips, now: now)
        XCTAssertEqual(stats.trips, 3)
        XCTAssertEqual(stats.rides, 6)
        XCTAssertEqual(stats.timeOnBoard, 3 * (120 + 900))
        XCTAssertEqual(stats.modes.map(\.key), [.bus, .suburban])
        XCTAssertEqual(stats.modes.map(\.count), [3, 3])
        XCTAssertEqual(stats.lines.first?.key.name, "S2")
        XCTAssertEqual(stats.lines.first?.count, 3)
        XCTAssertEqual(stats.topLine(of: .bus)?.key.name, "283")
        XCTAssertEqual(stats.topLine(of: .bus)?.count, 2)
        XCTAssertNil(stats.topLine(of: .tram))
        XCTAssertEqual(stats.routes.first?.count, 3)
        // Changing at Marienfelde is one visit per trip, not two.
        XCTAssertEqual(stats.stations.first { $0.key == "S Marienfelde" }?.count, 3)
    }

    func testCodableRoundTrip() throws {
        let t = trip(Date(timeIntervalSince1970: 1_800_000_000))
        let data = try JSONEncoder().encode([t])
        let decoded = try JSONDecoder().decode([TakenTrip].self, from: data)
        XCTAssertEqual(decoded, [t])
    }

    func testEmptyStats() {
        let stats = TripStats(trips: [])
        XCTAssertEqual(stats.trips, 0)
        XCTAssertTrue(stats.modes.isEmpty)
    }
}

final class ExitPreferenceTests: XCTestCase {
    private let south = Coordinate(latitude: 52.5000, longitude: 13.4000)
    private let north = Coordinate(latitude: 52.5011, longitude: 13.4000)

    private var platform: PlatformExitInfo {
        PlatformExitInfo(
            id: "osm-w1", stationId: "osm-r1", stationName: "U Alpha", lines: ["U8"],
            towardsStopId: nil, towardsStopName: "",
            exits: [
                PlatformExit(id: "s", name: "South", position: 0.05, coordinate: south),
                PlatformExit(id: "n", name: "North", position: 0.95, coordinate: north),
            ],
            ends: [south, north], center: Coordinate(latitude: 52.50055, longitude: 13.4)
        )
    }

    private var legs: [Leg] {
        let station = Place(kind: .stop, id: "9", name: "U Alpha", coordinate: Coordinate(latitude: 52.5005, longitude: 13.4))
        let from = Place(kind: .stop, id: "8", name: "U Gamma", coordinate: Coordinate(latitude: 52.49, longitude: 13.4))
        let target = Place(kind: .stop, id: "7", name: "Bus stop", coordinate: Coordinate(latitude: 52.51, longitude: 13.4))
        return [
            Leg(origin: from, destination: station, line: Line(name: "U8", product: .subway),
                stopovers: [Stopover(stop: from), Stopover(stop: station)]),
            Leg(origin: station, destination: target, walking: true),
        ]
    }

    func testPreferredExitWins() throws {
        var database = ExitDatabase(platforms: [platform])
        let computed = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: legs, database: database))
        XCTAssertEqual(computed.recommended?.exit.id, "n")
        XCTAssertEqual(computed.onward, "to:Bus stop")
        XCTAssertEqual(computed.preferenceKey, "osm-w1|to:Bus stop")

        database.preferences[computed.preferenceKey] = "s"
        let preferred = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: legs, database: database))
        XCTAssertEqual(preferred.recommended?.exit.id, "s")
        XCTAssertEqual(preferred.reason, .yourChoice)
        XCTAssertEqual(preferred.recommended?.section, .back)
    }

    func testPreferenceForAnotherDirectionIsIgnored() throws {
        var database = ExitDatabase(platforms: [platform])
        database.preferences["osm-w1|to:Elsewhere"] = "s"
        let advice = try XCTUnwrap(BoardingAdvisor.advice(forLegAt: 0, of: legs, database: database))
        XCTAssertEqual(advice.recommended?.exit.id, "n")
    }

    func testTakenLegRecordsTheExit() throws {
        let database = ExitDatabase(platforms: [platform])
        let advice = BoardingAdvisor.advice(for: Journey(legs: legs), database: database)
        let trip = TakenTrip(journey: Journey(legs: legs), advice: advice)
        XCTAssertEqual(trip.legs[0].exitId, "n")
        XCTAssertEqual(trip.legs[0].platformId, "osm-w1")
        XCTAssertEqual(trip.legs[0].preferenceKey, "osm-w1|to:Bus stop")
        XCTAssertEqual(trip.legs[0].section, .front)
        XCTAssertNil(trip.legs[1].exitId)
        // Changing the exit later still knows which end was the front.
        XCTAssertEqual(trip.legs[0].option(for: platform.exits[0])?.section, .back)
    }
}

final class TravelProgressTests: XCTestCase {
    func testStationNamesMatch() {
        XCTAssertEqual(StationName.key("S+U Yorckstr. (Berlin)"), StationName.key("Yorckstraße"))
        XCTAssertEqual(StationName.key("S Marienfelde"), StationName.key("Marienfelde"))
    }

    func testProgressCountsLinesAndStations() {
        let map = NetworkMap(lines: [
            .init(name: "S1", product: .suburban, paths: []), .init(name: "S2", product: .suburban, paths: []),
            .init(name: "U1", product: .subway, paths: []),
        ], stations: [
            .init(name: "Marienfelde", coordinate: Coordinate(latitude: 52.4, longitude: 13.3), lines: ["S2"]),
            .init(name: "Südkreuz", coordinate: Coordinate(latitude: 52.47, longitude: 13.36), lines: ["S2"]),
            .init(name: "Yorckstraße", coordinate: Coordinate(latitude: 52.49, longitude: 13.37), lines: ["S2", "U1"]),
        ])
        var ride = TakenLeg(lineName: "S2", product: .suburban, origin: "S Marienfelde", destination: "S+U Yorckstr. (Berlin)",
                            departure: nil, arrival: nil)
        ride.passed = ["S Südkreuz"]
        let bus = TakenLeg(lineName: "283", product: .bus, origin: "Sonnenscheinpfad", destination: "S Marienfelde",
                           departure: nil, arrival: nil)
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [bus, ride]
        let progress = TravelProgress(trips: [trip], map: map)
        let sbahn = progress.modes[0]
        XCTAssertEqual(sbahn.lines.count, 2)
        XCTAssertEqual(sbahn.linesRidden, 1)
        XCTAssertEqual(sbahn.stations.count, 3)
        XCTAssertEqual(sbahn.stoppedCount, 2)
        // Passed includes the stations where the user got on and off.
        XCTAssertEqual(sbahn.passedCount, 3)
        XCTAssertEqual(progress.modes[3].lines.map(\.name), ["283"])
        // Marienfelde is one station although the bus ends and the train starts there.
        XCTAssertEqual(progress.all.stoppedCount, 3)
    }

    func testBusLineListGivesTotal() {
        let bus = TakenLeg(lineName: "283", product: .bus, origin: "A", destination: "B", departure: nil, arrival: nil)
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [bus]
        let progress = TravelProgress(trips: [trip], map: nil, busLines: ["100", "283", "M19"])
        let buses = progress.modes[3]
        XCTAssertTrue(buses.hasLineCatalogue)
        XCTAssertEqual(buses.lines.count, 3)
        XCTAssertEqual(buses.linesRidden, 1)
        XCTAssertFalse(TravelProgress(trips: [trip], map: nil).modes[3].hasLineCatalogue)
        let data = Data(#"{"asOf":"x","lines":["100","N1"]}"#.utf8)
        XCTAssertEqual(BusLineList.load(from: data)?.lines, ["100", "N1"])
    }
}

final class RideSegmentTests: XCTestCase {
    private func c(_ lat: Double) -> Coordinate { Coordinate(latitude: lat, longitude: 13.4) }

    func testOnlyTheRiddenStretchOfTheLine() {
        let path = (0...10).map { c(52.40 + Double($0) * 0.01) }
        let map = NetworkMap(lines: [.init(name: "S2", product: .suburban, paths: [path])], stations: [
            .init(name: "Anfang", coordinate: path[0], lines: ["S2"]),
            .init(name: "Drei", coordinate: path[3], lines: ["S2"]),
            .init(name: "Sieben", coordinate: path[7], lines: ["S2"]),
            .init(name: "Ende", coordinate: path[10], lines: ["S2"]),
        ])
        let ride = TakenLeg(lineName: "S2", product: .suburban, origin: "S Drei", destination: "Sieben", departure: nil, arrival: nil)
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride, ride]
        let segments = RideSegments.segments(for: [trip], map: map)
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].count, 2)
        XCTAssertEqual(segments[0].coordinates.count, 5)
        XCTAssertEqual(segments[0].coordinates.first, path[3])
        XCTAssertEqual(segments[0].coordinates.last, path[7])
    }

    func testRecordedRouteWinsAndBackwardsRidesKeepTheirDirection() {
        var bus = TakenLeg(lineName: "283", product: .bus, origin: "A", destination: "B", departure: nil, arrival: nil)
        bus.route = [c(52.1), c(52.2), c(52.3)]
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [bus]
        XCTAssertEqual(RideSegments.segments(for: [trip], map: nil).first?.coordinates.count, 3)
        XCTAssertTrue(RideSegments.segments(for: [], map: nil).isEmpty)
        XCTAssertEqual(TakenLeg.sampled((0..<200).map { c(Double($0)) }, max: 60).count, 60)
    }
}

final class LineTerminiTests: XCTestCase {
    func testTerminiAreTheFurthestStations() {
        let c = { (lat: Double) in Coordinate(latitude: lat, longitude: 13.4) }
        let map = NetworkMap(lines: [.init(name: "U2", product: .subway, paths: [])], stations: [
            .init(name: "U Pankow (Berlin)", coordinate: c(52.57), lines: ["U2"]),
            .init(name: "U Alexanderplatz", coordinate: c(52.52), lines: ["U2"]),
            .init(name: "U Ruhleben", coordinate: c(52.45), lines: ["U2"]),
            .init(name: "U Other", coordinate: c(52.0), lines: ["U9"]),
        ])
        XCTAssertEqual(StationName.termini(of: "U2", in: map)?.sorted(), ["Pankow", "Ruhleben"])
        XCTAssertNil(StationName.termini(of: "U5", in: map))
    }

    func testTowardsAndLastRiddenAreCollected() {
        var ride = TakenLeg(lineName: "U2", product: .subway, origin: "A", destination: "B", departure: Date(timeIntervalSince1970: 1000), arrival: nil)
        ride.direction = "U Pankow (Berlin)"
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride, ride]
        let progress = TravelProgress(trips: [trip], map: nil)
        let entry = progress.modes.first { $0.product == .subway }!.lines.first { $0.name == "U2" }!
        XCTAssertEqual(entry.towards, ["Pankow"])
        XCTAssertEqual(entry.lastRidden, Date(timeIntervalSince1970: 1000))
    }
}

final class BusNetworkTests: XCTestCase {
    private let json = #"{"lines":{"100":{"product":"bus","termini":["Zoologischer Garten","Alexanderplatz"],"stops":[["Zoologischer Garten",52.5,13.33],["Hardenbergplatz",52.51,13.34],["Brandenburger Tor",52.52,13.38],["Alexanderplatz",52.52,13.41]]},"F10":{"product":"ferry","termini":["Wannsee","Kladow"],"stops":[["Wannsee",52.4,13.17],["Kladow",52.45,13.15]]}}}"#

    private func network() -> BusNetwork { BusNetwork.load(from: Data(json.utf8))! }

    func testStopsBetweenInEitherDirection() {
        let n = network()
        XCTAssertEqual(n.stops(on: "100", from: "Hardenbergplatz", to: "Alexanderplatz"), ["Hardenbergplatz", "Brandenburger Tor", "Alexanderplatz"])
        XCTAssertEqual(n.stops(on: "100", from: "Alexanderplatz", to: "Brandenburger Tor"), ["Alexanderplatz", "Brandenburger Tor"])
        XCTAssertTrue(n.stops(on: "100", from: "Nowhere", to: "Alexanderplatz").isEmpty)
    }

    func testBusProgressUsesCatalogueEndsAndInferredStops() {
        let ride = TakenLeg(lineName: "100", product: .bus, origin: "Hardenbergplatz", destination: "Alexanderplatz", departure: nil, arrival: nil)
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride]
        let progress = TravelProgress(trips: [trip], map: nil, busLines: ["100", "200"], busNetwork: network())
        let bus = progress.modes.first { $0.product == .bus }!
        XCTAssertTrue(bus.hasStationCatalogue)
        XCTAssertEqual(bus.stations.count, 4)
        XCTAssertEqual(bus.stoppedCount, 2)
        XCTAssertEqual(bus.passedCount, 3)
        XCTAssertEqual(bus.lines.first { $0.name == "100" }?.termini, ["Zoologischer Garten", "Alexanderplatz"])
        let ferry = progress.modes.first { $0.product == .ferry }!
        XCTAssertEqual(ferry.lines.map(\.name), ["F10"])
    }
}

final class BusRouteReuseTests: XCTestCase {
    private func c(_ lat: Double, _ lon: Double = 13.4) -> Coordinate { Coordinate(latitude: lat, longitude: lon) }

    private func ride(_ from: String, _ to: String, _ route: [Coordinate]) -> TakenLeg {
        var leg = TakenLeg(lineName: "283", product: .bus, origin: from, destination: to, departure: nil, arrival: nil)
        leg.route = route
        return leg
    }

    func testShorterRideOfTheSameBusLineLiesOnTheEarlierDrawing() {
        let long = (0...10).map { c(52.40 + Double($0) * 0.003) }
        // Another ride over part of the route, recorded with slightly different points beside it.
        let part = [c(52.4091, 13.40005), c(52.4151, 13.39995), c(52.4181, 13.40003)]
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride("A", "Z", long), ride("C", "F", part)]
        let segments = RideSegments.segments(for: [trip], map: nil)
        let clipped = segments.first { $0.id.lowercased().hasSuffix("|c|f") }
        XCTAssertNotNil(clipped)
        // Cut out of the long drawing: its middle points are the long route's own.
        XCTAssertTrue(long.contains(clipped!.coordinates[1]))
    }

    func testADifferentRouteKeepsItsOwnLine() {
        let long = (0...10).map { c(52.40 + Double($0) * 0.003) }
        let elsewhere = [c(52.40, 13.45), c(52.41, 13.45), c(52.42, 13.45)]
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride("A", "Z", long), ride("X", "Y", elsewhere)]
        let segments = RideSegments.segments(for: [trip], map: nil)
        XCTAssertEqual(segments.first { $0.id.lowercased().hasSuffix("|x|y") }?.coordinates, elsewhere)
    }
}

final class CurrentLocationNameTests: XCTestCase {
    func testRenamesStartAndKeepsSummaryInStep() {
        var walk = TakenLeg(lineName: nil, product: nil, origin: "Current Location", destination: "S Zoo", departure: nil, arrival: nil, walking: true)
        walk.originPoint = Coordinate(latitude: 52.5, longitude: 13.3)
        let ride = TakenLeg(lineName: "S5", product: .suburban, origin: "S Zoo", destination: "Alex", departure: nil, arrival: nil)
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [walk, ride]
        XCTAssertEqual(trip.currentLocationEnds.count, 1)
        XCTAssertNotNil(trip.currentLocationEnds[0].point)
        XCTAssertEqual(trip.nearbyStopName(leg: 0, isStart: true), "Near Zoo")
        trip.rename(leg: 0, isStart: true, to: "Tauentzienstraße 13")
        XCTAssertEqual(trip.origin, "Tauentzienstraße 13")
        XCTAssertTrue(trip.currentLocationEnds.isEmpty)
    }

    func testOldRouteAfterEditingTheStopIsIgnored() {
        func c(_ lat: Double) -> Coordinate { Coordinate(latitude: lat, longitude: 13.4) }
        let path = (0...10).map { c(52.40 + Double($0) * 0.01) }
        let map = NetworkMap(lines: [.init(name: "S2", product: .suburban, paths: [path])], stations: [
            .init(name: "Drei", coordinate: path[3], lines: ["S2"]),
            .init(name: "Sieben", coordinate: path[7], lines: ["S2"]),
            .init(name: "Ende", coordinate: path[10], lines: ["S2"]),
        ])
        // The route was recorded for a ride to the end of the line; the user then changed the stop to Sieben.
        var ride = TakenLeg(lineName: "S2", product: .suburban, origin: "Drei", destination: "Sieben", departure: nil, arrival: nil)
        ride.route = [path[3], path[6], path[10]]
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride]
        let segment = RideSegments.segments(for: [trip], map: map).first
        XCTAssertEqual(segment?.coordinates.last, path[7])
        // A line in the network data is drawn from the network, whatever was recorded.
        ride.route = [path[3], path[5], path[7]]
        trip.legs = [ride]
        XCTAssertEqual(RideSegments.segments(for: [trip], map: map).first?.coordinates.count, 5)
    }

    func testSwitchingTrainTakesTimesAndStopsFromTheRun() {
        var leg = TakenLeg(lineName: "S2", product: .suburban, origin: "A", destination: "C",
                           departure: Date(timeIntervalSince1970: 1000), arrival: Date(timeIntervalSince1970: 2000))
        leg.originId = "900000001"; leg.destinationId = "900000003"
        leg.tripId = "old"; leg.passed = ["A", "X", "C"]
        func stop(_ id: String, _ name: String, arr: Double?, dep: Double?) -> Stopover {
            Stopover(stop: Place(kind: .stop, id: id, name: name), arrival: arr.map { Date(timeIntervalSince1970: $0) },
                     departure: dep.map { Date(timeIntervalSince1970: $0) })
        }
        let a = Place(kind: .stop, id: "900000001", name: "A"), c = Place(kind: .stop, id: "900000003", name: "C")
        let run = Leg(origin: a, destination: c, stopovers: [
            stop("900000001", "A", arr: nil, dep: 400),
            stop("900000002", "B", arr: 700, dep: 720),
            stop("900000003", "C", arr: 1500, dep: nil)])
        let train = Departure(tripId: "new", when: Date(timeIntervalSince1970: 400),
                              plannedWhen: Date(timeIntervalSince1970: 400), direction: "Blankenfelde")
        XCTAssertTrue(leg.switchTo(departure: train, run: run))
        XCTAssertEqual(leg.tripId, "new")
        XCTAssertEqual(leg.departure, Date(timeIntervalSince1970: 400))
        XCTAssertEqual(leg.arrival, Date(timeIntervalSince1970: 1500))
        XCTAssertEqual(leg.passed, ["A", "B", "C"])
        XCTAssertEqual(leg.direction, "Blankenfelde")
        XCTAssertNil(leg.route)
    }

    func testSwitchingToATrainThatMissesTheDestinationChangesNothing() {
        var leg = TakenLeg(lineName: "S2", product: .suburban, origin: "A", destination: "Z",
                           departure: nil, arrival: nil)
        leg.tripId = "old"
        let p = Place(kind: .stop, id: "1", name: "A")
        let run = Leg(origin: p, destination: p, stopovers: [Stopover(stop: p), Stopover(stop: Place(kind: .stop, id: "2", name: "B"))])
        XCTAssertFalse(leg.switchTo(departure: Departure(tripId: "new"), run: run))
        XCTAssertEqual(leg.tripId, "old")
    }

    func testRecapCountsOnlyThePeriodAndFindsNewStations() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func trip(_ day: Int, from: String, to: String) -> TakenTrip {
            let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 8))!
            let leg = TakenLeg(lineName: "U2", product: .subway, origin: from, destination: to,
                               departure: start, arrival: start.addingTimeInterval(600))
            var t = TakenTrip(journey: Journey(legs: [Leg(origin: Place(kind: .stop, id: "1", name: from),
                                                          destination: Place(kind: .stop, id: "2", name: to))]))
            t.departure = start
            t.legs = [leg]
            return t
        }
        let all = [trip(1, from: "A", to: "B"), trip(10, from: "A", to: "C"), trip(11, from: "A", to: "C")]
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 12))!
        let march = Recap(trips: all, period: .month, containing: now, calendar: calendar)
        XCTAssertEqual(march.trips, 3)
        let week = Recap(trips: all, period: .week, containing: now, calendar: calendar)
        XCTAssertEqual(week.trips, 2)
        XCTAssertTrue(week.newStations.contains("C"))
        XCTAssertFalse(week.newStations.contains("A"))
        XCTAssertEqual(week.topStation?.key, "A")
        XCTAssertEqual(week.weekdayCounts.reduce(0, +), 2)
        XCTAssertEqual(week.weekdayCounts[calendar.component(.weekday, from: now) - 1], 0)

        XCTAssertEqual(march.buckets.count, 31)
        XCTAssertEqual(march.buckets.map(\.trips).reduce(0, +), 3)
        XCTAssertEqual(march.buckets[9].trips, 1)
        XCTAssertEqual(week.buckets.count, 7)
        XCTAssertEqual(march.peak?.hour, 8)
        XCTAssertEqual(march.hours.flatMap { $0 }.reduce(0, +), 3)
        XCTAssertEqual(march.topStationLines.map(\.name), ["U2"])
        XCTAssertTrue(march.worstDelays.isEmpty)
        let year = Recap(trips: all, period: .year, containing: now, calendar: calendar)
        XCTAssertEqual(year.buckets.map(\.trips), [0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0])

        let may = calendar.date(from: DateComponents(year: 2026, month: 5, day: 31))!
        XCTAssertEqual(Recap.periods(with: all, period: .month, now: may, calendar: calendar), [2])
        XCTAssertEqual(Recap.periods(with: all, period: .year, now: may, calendar: calendar), [0])
        XCTAssertEqual(Recap.trips(all, in: .week, containing: now, calendar: calendar).count, 2)
    }

    func testRecapListsTheLongestDelays() {
        func ride(_ line: String, late: Int?) -> TakenLeg {
            var leg = TakenLeg(lineName: line, product: .suburban, origin: "A", destination: "S Bernau (Berlin)", departure: nil, arrival: nil)
            leg.arrivalDelay = late
            return leg
        }
        let p = Place(kind: .stop, id: "1", name: "A")
        var trip = TakenTrip(journey: Journey(legs: [Leg(origin: p, destination: p)]))
        trip.legs = [ride("S1", late: 120), ride("S2", late: 840), ride("S3", late: nil), ride("S5", late: 30), ride("S7", late: 300), ride("S9", late: 360)]
        let recap = Recap(trips: [trip], period: .month, containing: trip.departure)
        XCTAssertEqual(recap.worstDelays.map(\.line.name), ["S2", "S9", "S7"])
        XCTAssertEqual(recap.worstDelays.first?.minutes, 14)
        XCTAssertEqual(recap.worstDelays.first?.towards, StationName.display("S Bernau (Berlin)"))
    }
}

/// A ride changed to another line between the same stops: the stations in between are the new line's.
final class EditedLineProgressTests: XCTestCase {
    private func c(_ lat: Double) -> Coordinate { Coordinate(latitude: lat, longitude: 13.4) }

    private var map: NetworkMap {
        let track = [c(52.50), c(52.53)]
        return NetworkMap(lines: [
            .init(name: "U8", product: .subway, paths: [track]),
            .init(name: "U2", product: .subway, paths: [track]),
        ], stations: [
            .init(name: "Anfang", coordinate: c(52.50), lines: ["U8", "U2"]),
            .init(name: "Bruecke", coordinate: c(52.51), lines: ["U8"]),
            .init(name: "Markt", coordinate: c(52.515), lines: ["U2"]),
            .init(name: "Ring", coordinate: c(52.52), lines: ["U8"]),
            .init(name: "Ende", coordinate: c(52.53), lines: ["U8", "U2"]),
        ])
    }

    private func progress(line: String, passed: [String]?) -> TravelProgress {
        var ride = TakenLeg(lineName: line, product: .subway, origin: "Anfang", destination: "Ende", departure: nil, arrival: nil)
        ride.passed = passed
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [ride]
        return TravelProgress(trips: [trip], map: map)
    }

    private func entry(_ name: String, in progress: TravelProgress) -> TravelProgress.StationEntry? {
        progress.all.stations.first { $0.name == name }
    }

    func testRidesWithoutRecordedStopsPassTheStationsOfTheLine() {
        let result = progress(line: "U8", passed: nil)
        XCTAssertEqual(entry("Bruecke", in: result)?.passed, 1)
        XCTAssertEqual(entry("Ring", in: result)?.passed, 1)
        XCTAssertEqual(entry("Markt", in: result)?.passed, 0)
        XCTAssertEqual(entry("Anfang", in: result)?.stopped, 1)
        XCTAssertEqual(entry("Ende", in: result)?.stopped, 1)
    }

    func testStopsRecordedForAnotherLineAreIgnored() {
        // The ride was the U8 (Bruecke, Ring) and was changed to the U2, which calls at Markt.
        let result = progress(line: "U2", passed: ["Bruecke", "Ring"])
        XCTAssertEqual(entry("Markt", in: result)?.passed, 1)
        XCTAssertEqual(entry("Bruecke", in: result)?.passed, 0)
        XCTAssertEqual(entry("Ring", in: result)?.passed, 0)
    }

    func testRecordedStopsOfTheSameLineAreKept() {
        let result = progress(line: "U8", passed: ["Bruecke"])
        XCTAssertEqual(entry("Bruecke", in: result)?.passed, 1)
        XCTAssertEqual(entry("Ring", in: result)?.passed, 0)
    }
}

final class OutAndBackLineTests: XCTestCase {
    /// A drawing that runs north along one track and back south along the other (as S2 does) must not
    /// make a short ride look like a trip to the end of the line and back.
    func testRideOnOutAndBackDrawingStaysBetweenItsStops() {
        func p(_ lat: Double, _ lon: Double) -> Coordinate { Coordinate(latitude: lat, longitude: lon) }
        let out = (0...10).map { p(52.40 + Double($0) * 0.01, 13.400) }
        let back = (0...10).reversed().map { p(52.40 + Double($0) * 0.01, 13.4004) }
        let map = NetworkMap(lines: [.init(name: "S2", product: .suburban, paths: [out + back])], stations: [
            .init(name: "Alpha", coordinate: p(52.43, 13.4002), lines: ["S2"]),
            .init(name: "Beta", coordinate: p(52.45, 13.4002), lines: ["S2"]),
        ])
        let ride = TakenLeg(lineName: "S2", product: .suburban, origin: "Alpha", destination: "Beta", departure: nil, arrival: nil)
        let stretch = RideSegments.networkStretch(of: ride, map: map)
        XCTAssertNotNil(stretch)
        let lats = stretch?.map(\.latitude) ?? []
        XCTAssertGreaterThanOrEqual(lats.min() ?? 0, 52.43 - 0.0001)
        XCTAssertLessThanOrEqual(lats.max() ?? 99, 52.45 + 0.0001)
        XCTAssertLessThanOrEqual(stretch?.count ?? 99, 4)
    }

    private func stretch(on path: [Coordinate], from a: Coordinate, to b: Coordinate) -> [Coordinate] {
        let map = NetworkMap(lines: [.init(name: "S2", product: .suburban, paths: [path])], stations: [
            .init(name: "Alpha", coordinate: a, lines: ["S2"]), .init(name: "Beta", coordinate: b, lines: ["S2"]),
        ])
        let ride = TakenLeg(lineName: "S2", product: .suburban, origin: "Alpha", destination: "Beta", departure: nil, arrival: nil)
        return RideSegments.networkStretch(of: ride, map: map) ?? []
    }

    /// The drawing reaches the stations themselves, also when its points are far apart or there are
    /// several of them near a station.
    func testStretchIsNotCutShort() {
        let sparse = [Coordinate(latitude: 52.40, longitude: 13.4), Coordinate(latitude: 52.50, longitude: 13.4)]
        let dense = (0...100).map { Coordinate(latitude: 52.40 + Double($0) * 0.001, longitude: 13.4) }
        let a = Coordinate(latitude: 52.4205, longitude: 13.4), b = Coordinate(latitude: 52.4605, longitude: 13.4)
        for path in [sparse, dense] {
            let points = stretch(on: path, from: a, to: b)
            XCTAssertLessThan(points.first?.distance(to: a) ?? 999, 5)
            XCTAssertLessThan(points.last?.distance(to: b) ?? 999, 5)
            let back = stretch(on: path, from: b, to: a)
            XCTAssertLessThan(back.first?.distance(to: b) ?? 999, 5)
            XCTAssertLessThan(back.last?.distance(to: a) ?? 999, 5)
        }
    }

    /// A ride over the point where a ring's drawing begins and ends takes the short way round.
    func testRingIsRiddenAcrossItsSeam() {
        func on(_ degrees: Double) -> Coordinate {
            Coordinate(latitude: 52.5 + 0.03 * sin(degrees * .pi / 180), longitude: 13.4 + 0.05 * cos(degrees * .pi / 180))
        }
        let ring = stride(from: 0.0, through: 360, by: 10).map(on)
        for (a, b) in [(340.0, 20.0), (20.0, 340.0)] {
            let points = stretch(on: ring, from: on(a), to: on(b))
            XCTAssertLessThan(points.first?.distance(to: on(a)) ?? 999, 5)
            XCTAssertLessThan(points.last?.distance(to: on(b)) ?? 999, 5)
            XCTAssertGreaterThan(points.map(\.longitude).min() ?? 0, 13.44)
        }
    }
}

/// A trip whose last stop was changed by hand must not count what the old connection had.
final class ChangedStopTests: XCTestCase {
    private func c(_ lat: Double, _ lon: Double = 13.4) -> Coordinate { Coordinate(latitude: lat, longitude: lon) }

    private var buses: BusNetwork {
        get throws {
            let stops = (0...4).map { "[\"\(["A", "B", "C", "D", "E"][$0])\", \(52.40 + Double($0) * 0.01), 13.4]" }.joined(separator: ", ")
            let json = "{\"lines\": {\"283\": {\"product\": \"bus\", \"termini\": [\"A\", \"E\"], \"stops\": [\(stops)]}}}"
            return try XCTUnwrap(BusNetwork.load(from: Data(json.utf8)))
        }
    }

    private func trip(to destination: String, route: [Coordinate]?) -> TakenTrip {
        var leg = TakenLeg(lineName: "283", product: .bus, origin: "A", destination: destination, departure: .now, arrival: .now)
        leg.route = route
        var trip = TakenTrip(journey: Journey(legs: []), recordedAt: .now)
        trip.legs = [leg]
        return trip
    }

    func testTheOldRouteIsCutAtTheNewStop() throws {
        // Recorded to E, a few metres beside the stops, then changed to C.
        let recorded = (0...8).map { c(52.40 + Double($0) * 0.005, 13.4002) }
        let points = try XCTUnwrap(RideSegments.segments(for: [trip(to: "C", route: recorded)], map: nil, buses: buses).first?.coordinates)
        XCTAssertEqual(points.first?.latitude ?? 0, 52.40, accuracy: 0.0005)
        XCTAssertEqual(points.last?.latitude ?? 0, 52.42, accuracy: 0.0005)
        // As recorded where nothing was changed.
        XCTAssertEqual(try RideSegments.segments(for: [trip(to: "E", route: recorded)], map: nil, buses: buses).first?.coordinates, recorded)
    }

    func testWithoutARouteTheBusIsDrawnFromStopToStop() throws {
        let points = try RideSegments.segments(for: [trip(to: "C", route: nil)], map: nil, buses: buses).first?.coordinates
        XCTAssertEqual(points?.count, 3)
        XCTAssertEqual(try buses.stretch(on: "283", from: "C", to: "A").first?.latitude ?? 0, 52.42, accuracy: 0.0001)
    }

    func testTheDelayAtTheOldStopIsNotCounted() {
        var changed = trip(to: "E", route: nil)
        changed.legs[0].arrivalDelay = 900
        changed.legs[0].departureDelay = 120
        changed.legs[0].rideDistance = 4_400
        XCTAssertEqual(Recap(trips: [changed], period: .month).lateMinutes, 15)
        changed.legs[0].destination = "C"
        changed.legs[0].forgetOldStop(isStart: false)
        let recap = Recap(trips: [changed], period: .month)
        XCTAssertEqual(recap.lateMinutes, 0)
        XCTAssertTrue(recap.worstDelays.isEmpty)
        XCTAssertNil(changed.legs[0].rideDistance)
        XCTAssertEqual(changed.legs[0].departureDelay, 120, "the train left as late as before")
    }

    func testAChangedTripIsKnownAsTheConnectionItCameFrom() {
        var changed = trip(to: "E", route: nil)
        let id = changed.journeyId
        XCTAssertFalse(changed.isEdited(from: id))
        changed.refreshSummary()
        XCTAssertTrue(changed.isEdited(from: id))
        XCTAssertNotEqual(changed.journeyId, id)
    }
}

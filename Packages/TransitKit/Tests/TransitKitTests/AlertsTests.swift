import XCTest
@testable import TransitKit

final class AlertsTests: XCTestCase {
    private let home = Place(kind: .location, id: "home", name: "Home")
    private let a = Place(kind: .stop, id: "1", name: "U Hermannplatz")
    private let b = Place(kind: .stop, id: "2", name: "U Kottbusser Tor")
    private let c = Place(kind: .stop, id: "3", name: "U Moritzplatz")
    private let d = Place(kind: .stop, id: "4", name: "S+U Alexanderplatz")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func ride(_ from: Place, _ to: Place, at minute: Double, for minutes: Double, line: String = "U8",
                      product: Product = .subway, stops: [Place] = []) -> Leg {
        let departs = start.addingTimeInterval(minute * 60)
        let arrives = departs.addingTimeInterval(minutes * 60)
        var stopovers: [Stopover]?
        if !stops.isEmpty {
            let all = [from] + stops + [to]
            stopovers = all.enumerated().map { index, place in
                let time = departs.addingTimeInterval(Double(index) * minutes * 60 / Double(all.count - 1))
                return Stopover(stop: place, arrival: time, departure: time)
            }
        }
        return Leg(origin: from, destination: to, departure: departs, arrival: arrives,
                   line: Line(name: line, product: product), direction: "Wittenau", stopovers: stopovers)
    }

    private func walk(_ from: Place, _ to: Place, at minute: Double, metres: Int) -> Leg {
        var leg = Leg(origin: from, destination: to, departure: start.addingTimeInterval(minute * 60),
                      arrival: start.addingTimeInterval((minute + 5) * 60), walking: true)
        leg.distance = metres
        return leg
    }

    // MARK: Disruptions

    func testDisruptionsCollectWarningsOncePerNotice() {
        var first = ride(a, b, at: 0, for: 5)
        first.remarks = [
            Remark(type: "hint", summary: "Bicycle conveyance"),
            Remark(type: "warning", summary: "Lift out of order", text: "The lift at <b>Kottbusser Tor</b> is out of order.&nbsp;"),
        ]
        var second = ride(b, d, at: 8, for: 10, line: "U1")
        second.remarks = [Remark(type: "warning", summary: "Lift out of order", text: "The lift at Kottbusser Tor is out of order.")]
        let journey = Journey(legs: [first, second])
        let disruptions = journey.disruptions
        XCTAssertEqual(disruptions.count, 1)
        XCTAssertEqual(disruptions[0].headline, "Lift out of order")
        XCTAssertEqual(disruptions[0].lines, ["U8", "U1"])
        XCTAssertEqual(disruptions[0].text, "The lift at Kottbusser Tor is out of order.")
        XCTAssertEqual(disruptions[0].details, "The lift at Kottbusser Tor is out of order.")
    }

    func testDisruptionsWithOneHeadlineAndDifferentTextsStayApart() {
        var first = ride(a, b, at: 0, for: 5)
        first.remarks = [Remark(type: "warning", summary: "Elevator out of service", text: "At Kottbusser Tor.")]
        var second = ride(b, d, at: 8, for: 10, line: "U1")
        second.remarks = [Remark(type: "warning", summary: "Elevator out of service", text: "At Prinzenstraße.")]
        let disruptions = Journey(legs: [first, second]).disruptions
        XCTAssertEqual(disruptions.map(\.text), ["At Kottbusser Tor.", "At Prinzenstraße."])
        XCTAssertEqual(Set(disruptions.map(\.id)).count, 2)
    }

    func testHeadlineFallsBackToFirstSentence() {
        let remark = Remark(type: "warning", text: "Construction work between A and B. Replacement buses run.")
        XCTAssertEqual(remark.headline, "Construction work between A and B.")
        XCTAssertNil(Remark(type: "warning").headline)
    }

    func testDecodesDepartureRemarks() throws {
        let json = """
        {"tripId":"t1","when":"2026-12-11T08:00:00+01:00","line":{"name":"M10","product":"tram"},
         "remarks":[{"type":"warning","summary":"Diversion","text":"Trams divert via X."}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let departure = try decoder.decode(Departure.self, from: Data(json.utf8))
        XCTAssertEqual(departure.disruptions.first?.headline, "Diversion")
        XCTAssertEqual(departure.disruptions.first?.lines, ["M10"])
    }

    // MARK: Trip alerts

    func testLeaveAlertAllowsForTheWalkAtTheUsersPace() {
        // 480 m at 4.8 km/h is 6 minutes; leave a minute earlier than that.
        let journey = Journey(legs: [walk(home, a, at: 0, metres: 480), ride(a, b, at: 6, for: 5)])
        let alerts = TripAlerts.plan(for: journey, speed: .normal, now: start.addingTimeInterval(-3600))
        let leave = try! XCTUnwrap(alerts.first { $0.kind == .leave })
        XCTAssertEqual(leave.fireDate.timeIntervalSince(start), -60, accuracy: 0.01)
        XCTAssertEqual(leave.title, "Leave now for the U8")
    }

    func testLeaveAlertWithoutWalkComesTwoMinutesBefore() {
        let journey = Journey(legs: [ride(a, b, at: 10, for: 5)])
        let leave = TripAlerts.plan(for: journey, speed: .normal, hints: [0: "Board at the front"],
                                    now: start).first { $0.kind == .leave }
        XCTAssertEqual(leave?.fireDate, start.addingTimeInterval(8 * 60))
        XCTAssertEqual(leave?.title, "U8 leaves in 2 min")
        XCTAssertTrue(leave?.body.hasSuffix("Board at the front.") ?? false)
    }

    func testGetOffAlertFiresAtTheStopBefore() {
        let first = ride(a, c, at: 0, for: 6, stops: [b])
        let second = ride(c, d, at: 10, for: 6, line: "U1")
        let journey = Journey(legs: [first, second])
        let alerts = TripAlerts.plan(for: journey, speed: .normal, exits: [0: "Oranienstraße"], now: start.addingTimeInterval(-600))
        let getOff = alerts.filter { $0.kind == .getOff }
        XCTAssertEqual(getOff.count, 2)
        // The stop before Moritzplatz is Kottbusser Tor, three minutes in.
        XCTAssertEqual(getOff[0].fireDate, start.addingTimeInterval(180))
        XCTAssertEqual(getOff[0].title, "Next stop: U Moritzplatz")
        XCTAssertTrue(getOff[0].body.hasPrefix("Take the exit to Oranienstraße. Change to the U1"))
        // No stopovers: 90 seconds before arriving.
        XCTAssertEqual(getOff[1].fireDate, start.addingTimeInterval(16 * 60 - 90))
        XCTAssertTrue(getOff[1].body.hasPrefix("That's where you get off."))
    }

    func testPastAlertsAreLeftOut() {
        let journey = Journey(legs: [ride(a, b, at: 0, for: 5)])
        XCTAssertEqual(TripAlerts.plan(for: journey, speed: .normal, now: start.addingTimeInterval(240)).count, 0)
    }

    func testChangeReportsNewCancellationAndDelay() {
        let planned = Journey(legs: [ride(a, b, at: 0, for: 5)])
        var cancelled = planned
        cancelled.legs[0].cancelled = true
        XCTAssertEqual(TripAlerts.change(from: planned, to: cancelled)?.kind, .cancelled)
        XCTAssertNil(TripAlerts.change(from: cancelled, to: cancelled))

        var late = planned
        late.legs[0].arrival = late.legs[0].arrival!.addingTimeInterval(5 * 60)
        late.legs[0].arrivalDelay = 300
        let alert = TripAlerts.change(from: planned, to: late)
        XCTAssertEqual(alert?.kind, .late)
        XCTAssertEqual(alert?.title, "U8 is running late")
        XCTAssertTrue(alert?.body.contains("(+5 min)") ?? false)

        var slightly = planned
        slightly.legs[0].arrival = slightly.legs[0].arrival!.addingTimeInterval(60)
        XCTAssertNil(TripAlerts.change(from: planned, to: slightly))
    }

    func testPhase() {
        let journey = Journey(legs: [ride(a, b, at: 0, for: 5), ride(b, d, at: 8, for: 5, line: "U1")])
        XCTAssertEqual(TripPhase.of(journey, at: start.addingTimeInterval(-60)), .before(leave: start))
        XCTAssertEqual(TripPhase.of(journey, at: start.addingTimeInterval(60)), .riding(legIndex: 0))
        XCTAssertEqual(TripPhase.of(journey, at: start.addingTimeInterval(6 * 60)), .changing(nextLegIndex: 1))
        XCTAssertEqual(TripPhase.of(journey, at: start.addingTimeInterval(9 * 60)), .riding(legIndex: 1))
        XCTAssertEqual(TripPhase.of(journey, at: start.addingTimeInterval(20 * 60)), .arrived)
    }

    // MARK: Last train

    func testNightLines() {
        XCTAssertTrue(LastTrain.isNightLine(Line(name: "N8", product: .bus)))
        XCTAssertTrue(LastTrain.isNightLine(Line(name: "N 40", product: .bus)))
        XCTAssertFalse(LastTrain.isNightLine(Line(name: "U8", product: .subway)))
        XCTAssertFalse(LastTrain.isNightLine(Line(name: "M41", product: .bus)))
        XCTAssertFalse(LastTrain.isNightLine(Line(name: "NE", product: .bus)))
    }

    func testFindsTheLastRegularConnection() {
        let u8a = Journey(legs: [ride(a, d, at: 0, for: 15)])
        let u8b = Journey(legs: [ride(a, d, at: 10, for: 15)])
        let n8 = Journey(legs: [ride(a, d, at: 30, for: 25, line: "N8", product: .bus)])
        let n8b = Journey(legs: [ride(a, d, at: 60, for: 25, line: "N8", product: .bus)])
        let found = LastTrain.find(in: [n8b, u8a, n8, u8b])
        XCTAssertEqual(found?.last, u8b)
        XCTAssertEqual(found?.night, n8)
        XCTAssertNil(LastTrain.find(in: [u8a, u8b]))
        // A regular connection after a night one: the regular service still runs.
        let u8late = Journey(legs: [ride(a, d, at: 40, for: 15)])
        XCTAssertNil(LastTrain.find(in: [u8a, n8, u8late]))
        // Already gone.
        XCTAssertNil(LastTrain.find(in: [n8, n8b])?.last)
        XCTAssertNotNil(LastTrain.find(in: [n8, n8b]))
    }

    func testLastTrainReminder() {
        let u8 = Journey(legs: [ride(a, d, at: 30, for: 15)])
        let n8 = Journey(legs: [ride(a, d, at: 60, for: 25, line: "N8", product: .bus)])
        let reminder = LastTrain(last: u8, night: n8).reminder(minutes: 15, destination: "Home")
        XCTAssertEqual(reminder?.fireDate, start.addingTimeInterval(15 * 60))
        XCTAssertEqual(reminder?.title, "Last train to Home in 15 min")
    }

    // MARK: Lift outages and door side

    func testLiftOutageAtTheArrivalStation() {
        let lift = PlatformExit(id: "l", name: "Lift to Alexanderstraße", position: 0.9, kind: .elevator)
        let stairs = PlatformExit(id: "s", name: "Stairs", position: 0.8)
        let remarks = [
            Remark(type: "warning", summary: "Bauarbeiten", text: "Zwischen A und B fahren Busse."),
            Remark(type: "warning", summary: "Aufzug außer Betrieb", text: "S+U Alexanderplatz: Der Aufzug zum Bahnsteig U8 ist außer Betrieb."),
        ]
        XCTAssertEqual(AccessOutage.outage(for: lift, at: "S+U Alexanderplatz Bhf (Berlin)", in: remarks)?.summary, "Aufzug außer Betrieb")
        XCTAssertNil(AccessOutage.outage(for: lift, at: "U Hermannplatz", in: remarks))
        XCTAssertNil(AccessOutage.outage(for: stairs, at: "S+U Alexanderplatz", in: remarks))
        let escalator = PlatformExit(id: "e", name: "Escalator", position: 0.5, kind: .escalator)
        XCTAssertNil(AccessOutage.outage(for: escalator, at: "S+U Alexanderplatz", in: remarks))
        // A remark from the station's own board needs no station name.
        let local = [Remark(type: "warning", text: "Fahrtreppe defekt.")]
        XCTAssertNotNil(AccessOutage.outage(for: escalator, at: "U Hermannplatz", in: local, atStation: true))

        let options = [BoardingOption(exit: stairs, positionAlongTrain: 0.8), BoardingOption(exit: lift, positionAlongTrain: 0.9)]
        XCTAssertEqual(AccessOutage.alternative(to: options[1], in: options)?.id, "s")
    }

    func testDoorSideDecoding() throws {
        let json = """
        {"stationId":"x","stationName":"U Alpha","lines":["U8"],"towardsStopName":"U Beta","exits":[],
         "doorSide":{"towards":"left","away":"right"}}
        """
        let info = try JSONDecoder().decode(PlatformExitInfo.self, from: Data(json.utf8))
        XCTAssertEqual(info.doorSide(travellingTowards: true), .left)
        XCTAssertEqual(info.doorSide(travellingTowards: false), .right)
        XCTAssertEqual(DoorSide.left.instruction, "Doors open on the left")
        let roundTrip = try JSONDecoder().decode(PlatformExitInfo.self, from: JSONEncoder().encode(info))
        XCTAssertEqual(roundTrip.doorSide, info.doorSide)
    }
}

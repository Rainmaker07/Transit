import XCTest
@testable import TransitKit

final class GroundTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    private func forecast(_ samples: [GroundSample]) -> Forecast { Forecast(steps: [], ground: samples) }

    func testFreezingRainIsIce() {
        let f = forecast([GroundSample(time: t, airTemp: -1, groundTemp: -1, precipitation: 0.6, code: 66)])
        let advice = f.groundAdvice(at: t)
        XCTAssertEqual(advice.risk, .ice)
        XCTAssertEqual(advice.message, "Icy: take care")
        XCTAssertEqual(advice.slowdown, 1.25, accuracy: 0.001)
    }

    func testWetThenFreezingIsPossibleIce() {
        let f = forecast([
            GroundSample(time: t.addingTimeInterval(-3 * 3600), airTemp: 3, groundTemp: 2, precipitation: 0.8, code: 61),
            GroundSample(time: t, airTemp: -1, groundTemp: -0.5, precipitation: 0, code: 3),
        ])
        XCTAssertEqual(f.groundAdvice(at: t).risk, .possibleIce)
    }

    func testDryColdIsClear() {
        let f = forecast([GroundSample(time: t, airTemp: -3, groundTemp: -4, precipitation: 0, code: 0)])
        XCTAssertEqual(f.groundAdvice(at: t), GroundAdvice.clear)
        XCTAssertEqual(Forecast(steps: []).groundAdvice(at: t), GroundAdvice.clear)
    }

    func testSnowOnTheGround() {
        let f = forecast([GroundSample(time: t, airTemp: 5, groundTemp: 3, snowDepth: 0.04, precipitation: 0, code: 3)])
        let advice = f.groundAdvice(at: t)
        XCTAssertEqual(advice.risk, .snow)
        XCTAssertEqual(advice.snowCm, 4)
        XCTAssertEqual(advice.message, "Snow on the ground (4 cm)")
        XCTAssertEqual(advice.slowdown, 1.08, accuracy: 0.001)
        // The slowdown can be turned off or up.
        XCTAssertEqual(f.groundAdvice(at: t, strength: 0).slowdown, 1)
        XCTAssertEqual(f.groundAdvice(at: t, strength: 1.5).slowdown, 1.12, accuracy: 0.001)
        XCTAssertEqual(advice.extra(forWalkOf: 20)?.minutes, 2)
        XCTAssertNil(GroundAdvice.clear.extra(forWalkOf: 20))
    }

    func testWarningRaisesRiskAndIsShown() {
        let alert = WinterAlert(kind: .ice, headline: "Official warning of black ice", onset: t.addingTimeInterval(-3600), expires: t.addingTimeInterval(3600))
        let advice = forecast([]).groundAdvice(at: t, alerts: [alert])
        XCTAssertEqual(advice.risk, .possibleIce)
        XCTAssertEqual(advice.warning, "Official warning of black ice")
        let expired = WinterAlert(kind: .ice, headline: "old", onset: t.addingTimeInterval(-7200), expires: t.addingTimeInterval(-3600))
        XCTAssertEqual(forecast([]).groundAdvice(at: t, alerts: [expired]).risk, .none)
    }

    func testParsesHourlyAndAlerts() throws {
        let json = #"{"minutely_15":{"time":[1800000900],"precipitation":[0.0]},"hourly":{"time":[1800000000,1800003600],"temperature_2m":[1.0,0.5],"soil_temperature_0cm":[0.2,null],"snow_depth":[0,0.02],"snowfall":[0,0.3],"precipitation":[0.4,0],"weather_code":[61,71]}}"#
        let f = try XCTUnwrap(Forecast.parse(Data(json.utf8)))
        XCTAssertEqual(f.ground.count, 2)
        XCTAssertEqual(f.ground[0].groundTemp, 0.2)
        XCTAssertNil(f.ground[1].groundTemp)
        XCTAssertEqual(f.ground[1].code, 71)

        let alerts = #"{"alerts":[{"event_de":"GLATTEIS","event_en":"black ice","headline_en":"Official WARNING of BLACK ICE","onset":"2026-12-14T06:00:00+01:00","expires":"2026-12-14T10:00:00+01:00"},{"event_de":"WIND","event_en":"wind","headline_en":"Wind"},{"event_de":"FROST","headline_de":"Frost"}]}"#
        let parsed = DWDAlerts.parse(Data(alerts.utf8))
        XCTAssertEqual(parsed.map(\.kind), [.ice, .frost])
        XCTAssertNotNil(parsed[0].onset)
        XCTAssertEqual(parsed[0].headline, "Official WARNING of BLACK ICE")
    }

    func testRiskyWalkMinutes() {
        let a = Place(kind: .stop, id: "1", name: "A"), b = Place(kind: .stop, id: "2", name: "B")
        let walk = Leg(origin: a, destination: b, departure: t, arrival: t.addingTimeInterval(600), walking: true)
        let journey = Journey(legs: [walk])
        let icy = forecast([GroundSample(time: t, airTemp: -1, groundTemp: -1, precipitation: 0.5, code: 66)])
        XCTAssertEqual(JourneyRanking.riskyWalkMinutes(journey, forecast: { _ in icy }, alerts: { _ in [] }), 10, accuracy: 0.01)
        XCTAssertEqual(JourneyRanking.riskyWalkMinutes(journey, forecast: { _ in Forecast(steps: []) }, alerts: { _ in [] }), 0)
    }
}

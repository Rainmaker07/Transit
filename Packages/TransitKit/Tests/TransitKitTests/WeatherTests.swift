import XCTest
@testable import TransitKit

final class WeatherTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func forecast(_ values: [Double]) -> Forecast {
        Forecast(steps: values.enumerated().map { index, mm in
            Forecast.Step(end: base.addingTimeInterval(Double(index + 1) * 900), mm: mm)
        })
    }

    func testPrecisionRounds() {
        let here = Coordinate(latitude: 52.4321, longitude: 13.3456)
        XCTAssertEqual(LocationPrecision.exact.apply(to: here), here)
        for precision in [LocationPrecision.m250, .km1] {
            let rounded = precision.apply(to: here)
            let limit = (precision.cell ?? 0) * 0.75
            XCTAssertLessThan(here.distance(to: rounded), limit)
            // The same cell gives the same point.
            let near = Coordinate(latitude: here.latitude + 0.00001, longitude: here.longitude)
            XCTAssertEqual(precision.apply(to: near), rounded)
        }
        XCTAssertNotEqual(LocationPrecision.km1.apply(to: here), LocationPrecision.m250.apply(to: here))
    }

    func testParsesOpenMeteo() throws {
        let json = #"{"current":{"temperature_2m":3.5},"minutely_15":{"time":[1800000900,1800001800],"precipitation":[0.0,0.4]}}"#
        let f = try XCTUnwrap(Forecast.parse(Data(json.utf8)))
        XCTAssertEqual(f.steps.count, 2)
        XCTAssertEqual(f.temperature, 3.5)
        XCTAssertEqual(f.steps[1].mm, 0.4)
        XCTAssertNil(Forecast.parse(Data("{}".utf8)))
    }

    func testRainDuringWalk() {
        let f = forecast([0, 0.5, 0.5, 0])
        // The walk covers the two wet steps.
        let walk = WalkRain.outlook(f, from: base.addingTimeInterval(900), to: base.addingTimeInterval(2700))
        guard case .during(_, let mm) = walk else { return XCTFail("expected rain") }
        XCTAssertEqual(mm, 1.0, accuracy: 0.01)
        XCTAssertNotNil(walk.message)
    }

    func testDryThenRainSoon() {
        let f = forecast([0, 0, 0.6, 0.6])
        let walk = WalkRain.outlook(f, from: base, to: base.addingTimeInterval(1000))
        XCTAssertEqual(walk, .soonAfter(minutes: 13))
        XCTAssertEqual(WalkRain.outlook(forecast([0, 0, 0, 0]), from: base, to: base.addingTimeInterval(900)), .dry)
    }

    func testRainStarts() {
        let f = forecast([0, 0, 0.3, 0.3, 0])
        XCTAssertEqual(f.nextRain(after: base), base.addingTimeInterval(1800))
        XCTAssertEqual(f.rainStops(after: base.addingTimeInterval(1900)), base.addingTimeInterval(3600))
        XCTAssertNil(f.rainStops(after: base))
    }

    func testArrivalNote() {
        let f = forecast([0, 0, 0.5, 0.5, 0])
        XCTAssertEqual(WalkRain.arrivalNote(f, at: base, place: "Home"), "Rain at Home about 30 min after you arrive")
        XCTAssertEqual(WalkRain.arrivalNote(f, at: base.addingTimeInterval(1900), place: "Home"),
                       "Light rain at Home when you arrive, easing about 28 min later")
        XCTAssertNil(WalkRain.arrivalNote(forecast([0, 0, 0]), at: base, place: "Home"))
    }
}

final class WeatherKitStepTests: XCTestCase {
    func testMinutesBecomeQuarterHourSteps() {
        let base = Date(timeIntervalSince1970: 900 * 1000)
        // 15 minutes at 4 mm/h (1 mm), then 15 minutes dry.
        let samples = (0..<30).map { (time: base.addingTimeInterval(Double($0) * 60), mmPerHour: $0 < 15 ? 4.0 : 0.0) }
        let steps = Forecast.steps(fromMinutely: samples)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].mm, 1.0, accuracy: 0.001)
        XCTAssertEqual(steps[0].end, base.addingTimeInterval(900))
        XCTAssertEqual(steps[1].mm, 0, accuracy: 0.001)
    }

    func testReplacingRainKeepsGround() {
        let ground = [GroundSample(time: .now, airTemp: 1, groundTemp: -1, snowDepth: nil, snowfall: nil, precipitation: nil, code: nil)]
        let old = Forecast(steps: [.init(end: .now, mm: 1)], temperature: 3, ground: ground)
        let new = old.replacingRain(steps: [.init(end: .now, mm: 0)], temperature: 5)
        XCTAssertEqual(new.steps.first?.mm, 0)
        XCTAssertEqual(new.temperature, 5)
        XCTAssertEqual(new.ground.count, 1)
        XCTAssertEqual(old.replacingRain(steps: [], temperature: nil).steps.count, 1)
    }
}

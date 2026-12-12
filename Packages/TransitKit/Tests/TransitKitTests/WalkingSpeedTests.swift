import XCTest
@testable import TransitKit

final class WalkingSpeedTests: XCTestCase {
    func testFromATimedWalk() throws {
        // 600 m in 9 minutes: 4 km/h.
        let speed = try XCTUnwrap(WalkingSpeed(distance: 600, duration: 9 * 60))
        XCTAssertEqual(speed.kmh, 4.0, accuracy: 0.01)
        XCTAssertEqual(speed.duration(forMeters: 300), 270, accuracy: 0.5)
    }

    func testRejectsNonsense() {
        XCTAssertNil(WalkingSpeed(distance: 10, duration: 60))
        XCTAssertNil(WalkingSpeed(distance: 500, duration: 5))
        XCTAssertNil(WalkingSpeed(distance: 500, duration: 30))  // 60 km/h
        XCTAssertNil(WalkingSpeed(distance: 100, duration: 600)) // 0.6 km/h
    }

    func testClampsTheNumber() {
        XCTAssertEqual(WalkingSpeed(kmh: 20).kmh, 8, accuracy: 0.001)
        XCTAssertEqual(WalkingSpeed(kmh: 0.5).kmh, 2, accuracy: 0.001)
    }

    func testApiPreset() {
        XCTAssertEqual(WalkingSpeed(kmh: 3.0).apiPreset, "slow")
        XCTAssertEqual(WalkingSpeed.normal.apiPreset, "normal")
        XCTAssertEqual(WalkingSpeed(kmh: 5.4).apiPreset, "normal")
        XCTAssertEqual(WalkingSpeed(kmh: 7).apiPreset, "fast")
    }

    func testCodable() throws {
        let speed = WalkingSpeed(kmh: 5.2)
        let back = try JSONDecoder().decode(WalkingSpeed.self, from: JSONEncoder().encode(speed))
        XCTAssertEqual(back, speed)
    }
}

import XCTest
@testable import TransitKit

final class AlertPreferencesTests: XCTestCase {
    func testQuietWhileTheTripIsOnTheLockScreenByDefault() {
        let preferences = AlertPreferences()
        XCTAssertFalse(preferences.allows(.getOff, activityShowing: true))
        XCTAssertTrue(preferences.allows(.getOff, activityShowing: false))
        XCTAssertTrue(preferences.allows(.lastTrain, activityShowing: true))
        XCTAssertEqual(preferences.muted.withActivity, ["late", "cancelled", "missed"])
        XCTAssertEqual(preferences.muted.never, [])
    }

    func testEachSortHasItsOwnChoice() {
        let preferences = AlertPreferences(modes: [.changes: .always, .delays: .never])
        XCTAssertTrue(preferences.allows(.cancelled, activityShowing: true))
        XCTAssertTrue(preferences.allows(.missed, activityShowing: true))
        XCTAssertFalse(preferences.allows(.late, activityShowing: false))
        XCTAssertFalse(preferences.allows(.leave, activityShowing: true))
        XCTAssertEqual(preferences.muted.never, ["late"])
        XCTAssertEqual(preferences.muted.withActivity, [])
    }
}

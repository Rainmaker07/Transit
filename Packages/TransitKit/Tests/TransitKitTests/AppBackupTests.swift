import XCTest
@testable import TransitKit

final class AppBackupTests: XCTestCase {
    func testRoundTrip() throws {
        let backup = try AppBackup(preferences: ["walkingSpeed": Data([1, 2]), "vbbOnly": true, "name": "Flink"],
                                   files: ["taken_trips.json": Data("[]".utf8)])
        let back = try AppBackup.decode(try backup.encoded())
        let prefs = try back.preferenceValues()
        XCTAssertEqual(prefs["vbbOnly"] as? Bool, true)
        XCTAssertEqual(prefs["name"] as? String, "Flink")
        XCTAssertEqual(back.files["taken_trips.json"], Data("[]".utf8))
    }

    func testRejectsOtherFilesAndUnsafeNames() throws {
        XCTAssertThrowsError(try AppBackup.decode(Data("{}".utf8)))
        let backup = try AppBackup(preferences: [:], files: ["../evil": Data(), "ok.json": Data(), ".hidden": Data()])
        XCTAssertEqual(Array(backup.safeFiles.keys), ["ok.json"])
    }

    func testLeavesOutValuesAPropertyListCannotHold() throws {
        let backup = try AppBackup(preferences: ["good": 1, "bad": NSObject()], files: [:])
        XCTAssertEqual(try backup.preferenceValues().keys.sorted(), ["good"])
    }
}

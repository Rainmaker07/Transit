import XCTest
@testable import TransitKit

final class SyncEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    private func item(_ id: String, _ text: String, kind: String = "trip", modified: Date = .distantPast) -> SyncItem {
        SyncItem(kind: kind, id: id, payload: Data(text.utf8), modified: modified)
    }

    /// An engine that has uploaded these items.
    private func inStep(_ items: [SyncItem]) -> SyncEngine {
        var engine = SyncEngine()
        engine.detect(local: items, now: t0)
        engine.uploaded(engine.pending().uploads)
        return engine
    }

    func testNewItemsAreUploaded() {
        var engine = SyncEngine()
        engine.detect(local: [item("1", "a"), item("2", "b", kind: "event")], now: t0)
        XCTAssertEqual(engine.pending().uploads, ["event/2", "trip/1"])
        XCTAssertEqual(engine.pending().deletions, [])
        engine.uploaded(["trip/1", "event/2"])
        XCTAssertEqual(engine.pending().uploads, [])
        XCTAssertEqual(engine.syncedCount, 2)
    }

    func testAChangeIsUploadedOnceAndAnUnchangedItemNot() {
        var engine = inStep([item("1", "a"), item("2", "b")])
        engine.detect(local: [item("1", "a2"), item("2", "b")], now: at(5))
        XCTAssertEqual(engine.pending().uploads, ["trip/1"])
        XCTAssertEqual(engine.modified("trip/1"), at(5))
    }

    func testADeleteIsUploaded() {
        var engine = inStep([item("1", "a"), item("2", "b")])
        engine.detect(local: [item("2", "b")], now: at(5))
        XCTAssertEqual(engine.pending().deletions, ["trip/1"])
        engine.deletedInCloud(["trip/1"])
        XCTAssertNil(engine.entries["trip/1"])
    }

    func testSomethingMadeAndRemovedBeforeUploadLeavesNothing() {
        var engine = SyncEngine()
        engine.detect(local: [item("1", "a")], now: t0)
        engine.detect(local: [], now: at(1))
        XCTAssertEqual(engine.pending().uploads, [])
        XCTAssertEqual(engine.pending().deletions, [])
    }

    func testNewRemoteItemsAreApplied() {
        var engine = inStep([item("1", "a")])
        let outcome = engine.merge(SyncRemote(upserts: [item("9", "z", modified: at(3))]))
        XCTAssertEqual(outcome.apply.map(\.key), ["trip/9"])
        XCTAssertEqual(engine.pending().uploads, [])
        // After applying, local has it: nothing to upload, nothing deleted.
        engine.detect(local: [item("1", "a"), item("9", "z")], now: at(4))
        XCTAssertEqual(engine.pending().uploads, [])
    }

    func testARemoteEditOfAnUnchangedItemIsApplied() {
        var engine = inStep([item("1", "a")])
        let outcome = engine.merge(SyncRemote(upserts: [item("1", "a-remote", modified: at(3))]))
        XCTAssertEqual(outcome.apply.map(\.payload), [Data("a-remote".utf8)])
    }

    func testTheNewerEditWinsWhenBothChanged() {
        var engine = inStep([item("1", "a")])
        engine.detect(local: [item("1", "local")], now: at(10))
        // The cloud's edit is older: ours stays and is uploaded.
        var older = engine
        XCTAssertTrue(older.merge(SyncRemote(upserts: [item("1", "remote", modified: at(5))])).apply.isEmpty)
        XCTAssertEqual(older.pending().uploads, ["trip/1"])
        // The cloud's edit is newer: it replaces ours.
        let newer = engine.merge(SyncRemote(upserts: [item("1", "remote", modified: at(20))]))
        XCTAssertEqual(newer.apply.map(\.payload), [Data("remote".utf8)])
        XCTAssertEqual(engine.pending().uploads, [])
    }

    func testAnEditBeatsADelete() {
        // Deleted here at 10, edited elsewhere at 20: it comes back.
        var engine = inStep([item("1", "a")])
        engine.detect(local: [], now: at(10))
        let outcome = engine.merge(SyncRemote(upserts: [item("1", "edited", modified: at(20))]))
        XCTAssertEqual(outcome.apply.map(\.key), ["trip/1"])
        XCTAssertEqual(engine.pending().deletions, [])
        // Edited elsewhere at 5, deleted here later: the delete stands.
        var later = inStep([item("1", "a")])
        later.detect(local: [], now: at(10))
        XCTAssertTrue(later.merge(SyncRemote(upserts: [item("1", "edited", modified: at(5))])).apply.isEmpty)
        XCTAssertEqual(later.pending().deletions, ["trip/1"])
    }

    func testARemoteDeleteRemovesAnUnchangedItemButNotAnEditedOne() {
        var engine = inStep([item("1", "a"), item("2", "b")])
        engine.detect(local: [item("1", "a"), item("2", "b-edited")], now: at(5))
        let outcome = engine.merge(SyncRemote(deletions: ["trip/1", "trip/2"]))
        XCTAssertEqual(outcome.remove, ["trip/1"])
        // The edited one is uploaded again.
        XCTAssertEqual(engine.pending().uploads, ["trip/2"])
    }

    func testASnapshotRemovesWhatTheCloudNoLongerHas() {
        var engine = inStep([item("1", "a"), item("2", "b")])
        engine.detect(local: [item("1", "a"), item("2", "b"), item("3", "new")], now: at(5))
        let outcome = engine.merge(SyncRemote(upserts: [item("2", "b", modified: t0)], isSnapshot: true))
        // 1 is gone from the cloud; 3 was never uploaded and stays.
        XCTAssertEqual(outcome.remove, ["trip/1"])
        XCTAssertEqual(engine.pending().uploads, ["trip/3"])
    }

    func testTheFirstSyncOfTwoDevicesJoinsThem() {
        var phone = SyncEngine()
        phone.detect(local: [item("1", "a"), item("2", "b")], now: at(1))
        var ipad = SyncEngine()
        ipad.detect(local: [item("3", "c")], now: at(2))
        // The phone uploads; the iPad downloads what the phone sent and uploads its own.
        let sent = phone.pending().uploads.map { item(String($0.dropFirst(5)), $0 == "trip/1" ? "a" : "b", modified: at(1)) }
        let outcome = ipad.merge(SyncRemote(upserts: sent, isSnapshot: true))
        XCTAssertEqual(Set(outcome.apply.map(\.key)), ["trip/1", "trip/2"])
        XCTAssertTrue(outcome.remove.isEmpty)
        XCTAssertEqual(ipad.pending().uploads, ["trip/3"])
    }

    func testRebaseKeepsADifferentWritingFromLookingLikeAChange() {
        var engine = SyncEngine()
        _ = engine.merge(SyncRemote(upserts: [item("1", "{\"a\":1}", modified: at(1))]))
        // This device writes the same item a little differently.
        let local = [item("1", "{ \"a\": 1 }")]
        engine.rebase(keys: ["trip/1"], local: local)
        engine.detect(local: local, now: at(2))
        XCTAssertEqual(engine.pending().uploads, [])
    }

    func testTheEngineSurvivesBeingSaved() throws {
        let engine = inStep([item("1", "a")])
        let again = try JSONDecoder().decode(SyncEngine.self, from: JSONEncoder().encode(engine))
        XCTAssertEqual(again, engine)
    }

    func testKeysSplitAtTheFirstSlash() {
        XCTAssertEqual(SyncItem.split("trip/ABC/def")?.kind, "trip")
        XCTAssertEqual(SyncItem.split("trip/ABC/def")?.id, "ABC/def")
        XCTAssertNil(SyncItem.split("nothing"))
    }

    func testFingerprintsDifferForDifferentContent() {
        XCTAssertEqual(SyncEngine.fingerprint(Data("a".utf8)), SyncEngine.fingerprint(Data("a".utf8)))
        XCTAssertNotEqual(SyncEngine.fingerprint(Data("a".utf8)), SyncEngine.fingerprint(Data("b".utf8)))
    }
}

final class PreferenceMergeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testEqualValuesNeedNothing() {
        XCTAssertEqual(PreferenceMerge.decide(local: "a", cloud: "a", lastSeen: "x", localModified: t0, cloudModified: t0), .none)
        XCTAssertEqual(PreferenceMerge.decide(local: nil, cloud: nil, lastSeen: nil, localModified: t0, cloudModified: nil), .none)
    }

    func testOnlyOneSideChangedFollowsThatSide() {
        XCTAssertEqual(PreferenceMerge.decide(local: "new", cloud: "old", lastSeen: "old", localModified: t0, cloudModified: t0), .push)
        XCTAssertEqual(PreferenceMerge.decide(local: "old", cloud: "new", lastSeen: "old", localModified: t0, cloudModified: t0), .pull)
    }

    func testFirstTimeTakesWhicheverSideHasAValue() {
        XCTAssertEqual(PreferenceMerge.decide(local: "a", cloud: nil, lastSeen: nil, localModified: t0, cloudModified: nil), .push)
        XCTAssertEqual(PreferenceMerge.decide(local: nil, cloud: "b", lastSeen: nil, localModified: t0, cloudModified: t0), .pull)
    }

    func testBothChangedTheNewerWins() {
        let later = t0.addingTimeInterval(60)
        XCTAssertEqual(PreferenceMerge.decide(local: "l", cloud: "c", lastSeen: "x", localModified: later, cloudModified: t0), .push)
        XCTAssertEqual(PreferenceMerge.decide(local: "l", cloud: "c", lastSeen: "x", localModified: t0, cloudModified: later), .pull)
    }

    func testRemovingASettingIsSynced() {
        XCTAssertEqual(PreferenceMerge.decide(local: nil, cloud: "home", lastSeen: "home", localModified: t0, cloudModified: t0), .push)
        XCTAssertEqual(PreferenceMerge.decide(local: "home", cloud: nil, lastSeen: "home", localModified: t0, cloudModified: t0), .pull)
    }
}

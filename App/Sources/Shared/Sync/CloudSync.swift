import CloudKit
import Foundation
import Observation
import TransitKit

/// Keeps trips, calendar events, labels and shift templates in step through the user's private iCloud
/// database, and settings, places and commute trips through iCloud's key-value store.
///
/// The decisions are made by `SyncEngine` (tested); this class gathers the items, talks to iCloud
/// and applies what comes back. It is off until the user turns it on in Settings.
@MainActor
@Observable
final class CloudSync {
    static let shared = CloudSync()
    nonisolated static let enabledKey = "icloudSync"
    nonisolated static let lastKey = "icloudLastSynced"

    enum State: Equatable {
        case off, idle, syncing, signedOut
        case failed(String)
    }

    private(set) var state: State
    private(set) var lastSynced: Date?
    private(set) var syncedItems = 0
    /// Builds without the iCloud entitlement (the ones Xcode runs for debugging) must not touch iCloud.
    static var isAvailable: Bool {
        #if DEBUG
        return false
        #else
        return true
        #endif
    }

    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                // Joining again: what is here and what is in iCloud are merged, nothing is deleted by it.
                Self.resetFiles()
                PreferenceSync.shared.reset()
                state = .idle
                PreferenceSync.shared.start()
                requestSync()
            } else {
                pending?.cancel()
                state = .off
            }
        }
    }

    @ObservationIgnored private weak var trips: TakenTripStore?
    @ObservationIgnored private weak var planner: PlannerStore?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnotherPass = false
    /// Set while iCloud's changes are written into the stores, so they aren't taken for the user's own.
    @ObservationIgnored private(set) var isApplying = false

    private init() {
        let on = Self.isAvailable && UserDefaults.standard.bool(forKey: Self.enabledKey)
        isEnabled = on
        state = on ? .idle : .off
        lastSynced = UserDefaults.standard.object(forKey: Self.lastKey) as? Date
    }

    /// Called once the stores exist.
    func attach(trips: TakenTripStore, planner: PlannerStore) {
        self.trips = trips
        self.planner = planner
        guard isEnabled else { return }
        PreferenceSync.shared.start()
        requestSync(after: 1)
    }

    /// A store saved something.
    func localChanged() {
        guard isEnabled, !isApplying else { return }
        requestSync(after: 4)
    }

    func appBecameActive() {
        guard isEnabled else { return }
        PreferenceSync.shared.sync()
        requestSync(after: 1)
    }

    func requestSync(after seconds: Double = 0) {
        guard isEnabled else { return }
        pending?.cancel()
        pending = Task {
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            // On its own: the next request cancels this wait, which must not cut a running sync short.
            Task { await syncNow() }
        }
    }

    // MARK: A pass

    /// More deletions than this at once, and more than half of what was in step, look like something
    /// went wrong on this device, not like something the user meant.
    private static let deletionLimit = 25

    func syncNow() async {
        guard isEnabled, let trips, let planner else { return }
        guard !isSyncing else { needsAnotherPass = true; return }
        isSyncing = true
        state = .syncing
        defer {
            isSyncing = false
            if needsAnotherPass { needsAnotherPass = false; requestSync(after: 1) }
        }
        let client = CloudKitClient()
        var attempt = 0
        while true {
            attempt += 1
            do {
                switch try await client.accountStatus() {
                case .available: break
                case .noAccount:
                    state = .signedOut
                    return
                default:
                    state = .failed("iCloud isn't available right now.")
                    return
                }
                try await client.ensureZone()
                try await pass(client: client, trips: trips, planner: planner)
                return
            } catch {
                if attempt == 1, let reset = Self.resetNeeded(for: error) {
                    // The change token ran out, or the zone was deleted: start over from what is in iCloud.
                    Self.removeFile(Self.tokenURL)
                    if reset { Self.removeFile(Self.engineURL) }
                    continue
                }
                state = .failed(Self.describe(error))
                return
            }
        }
    }

    private func pass(client: CloudKitClient, trips: TakenTripStore, planner: PlannerStore) async throws {
        func snapshot() -> SyncSnapshot {
            SyncSnapshot(trips: trips.trips, events: planner.events, labels: planner.customLabels,
                         templates: planner.templatesChanged ? planner.templates : [])
        }
        let before = snapshot()
        var (engine, local) = await Task.detached(priority: .utility) {
            var engine = Self.loadEngine()
            let items = before.items()
            engine.detect(local: items)
            return (engine, items)
        }.value

        let askedToDelete = engine.pending().deletions.count
        if askedToDelete > Self.deletionLimit, askedToDelete * 2 > engine.syncedCount + askedToDelete {
            state = .failed("\(askedToDelete) items disappeared from this iPhone at once, so nothing was sent. If you meant it, turn iCloud sync off and on again.")
            return
        }
        Self.save(engine)

        // What iCloud has.
        let changes = try await client.changes(since: Self.loadToken())
        let received = changes.remote
        // Again as it is now: what the user changed while iCloud answered must not be overwritten.
        let now = snapshot()
        let known = engine
        let step = await Task.detached(priority: .utility) {
            var engine = known
            let items = now.items()
            engine.detect(local: items)
            let usable = received.upserts.filter(SyncSnapshot.canRead)
            let outcome = engine.merge(SyncRemote(upserts: usable, deletions: received.deletions, isSnapshot: received.isSnapshot))
            return (engine: engine, items: items, outcome: outcome)
        }.value
        engine = step.engine
        local = step.items
        let outcome = step.outcome
        if !outcome.apply.isEmpty || !outcome.remove.isEmpty {
            isApplying = true
            trips.applySync(outcome)
            planner.applySync(outcome)
            isApplying = false
            let applied = snapshot(), merged = engine
            (engine, local) = await Task.detached(priority: .utility) {
                var engine = merged
                let items = applied.items()
                engine.rebase(keys: outcome.apply.map(\.key), local: items)
                return (engine, items)
            }.value
        }

        // What this device has that iCloud doesn't.
        let todo = engine.pending()
        let byKey = Dictionary(local.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let uploads = todo.uploads.compactMap { key in
            byKey[key].map { (key: key, payload: $0.payload, modified: engine.modified(key)) }
        }
        let sent = try await client.send(uploads, deleting: todo.deletions)
        engine.uploaded(sent.saved)
        engine.deletedInCloud(sent.deleted)
        Self.save(engine)
        if let token = changes.token { Self.save(token: token) }

        syncedItems = engine.syncedCount
        if let error = sent.firstError {
            state = .failed(Self.describe(error))
        } else if !sent.failed.isEmpty {
            state = .failed("\(sent.failed.count) items are too large to sync.")
        } else {
            lastSynced = .now
            UserDefaults.standard.set(lastSynced, forKey: Self.lastKey)
            state = .idle
        }
    }

    // MARK: Errors

    /// nil: not a reason to start over; false: forget the token; true: forget everything.
    private static func resetNeeded(for error: Error) -> Bool? {
        switch (error as? CKError)?.code {
        case .changeTokenExpired: return false
        case .userDeletedZone, .zoneNotFound: return true
        default: return nil
        }
    }

    static func describe(_ error: Error) -> String {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .notAuthenticated: return "Sign in to iCloud in the Settings app."
        case .networkUnavailable, .networkFailure: return "No connection. Flink tries again later."
        case .quotaExceeded: return "Your iCloud storage is full."
        case .requestRateLimited, .zoneBusy, .serviceUnavailable: return "iCloud is busy. Flink tries again later."
        case .permissionFailure, .missingEntitlement: return "This build of Flink isn't set up for iCloud."
        case .partialFailure:
            if let first = error.partialErrorsByItemID?.values.first { return describe(first) }
            return error.localizedDescription
        default: return error.localizedDescription
        }
    }

    // MARK: Files

    nonisolated private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    // Not .json: backups carry the .json files, and this belongs to this device only.
    nonisolated private static var engineURL: URL { directory.appendingPathComponent("sync_engine.dat") }
    private static var tokenURL: URL { directory.appendingPathComponent("sync_token.dat") }

    nonisolated private static func loadEngine() -> SyncEngine {
        (try? Data(contentsOf: engineURL)).flatMap { try? JSONDecoder().decode(SyncEngine.self, from: $0) } ?? SyncEngine()
    }

    private static func save(_ engine: SyncEngine) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(engine) { try? data.write(to: engineURL, options: .atomic) }
    }

    private static func loadToken() -> Data? { try? Data(contentsOf: tokenURL) }

    private static func save(token: Data) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? token.write(to: tokenURL, options: .atomic)
    }

    private static func removeFile(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    private static func resetFiles() {
        removeFile(engineURL)
        removeFile(tokenURL)
    }
}

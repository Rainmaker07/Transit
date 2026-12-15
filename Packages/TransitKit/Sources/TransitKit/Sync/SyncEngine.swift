import Foundation

/// One thing that is kept in step between devices: a trip, an event, a label, a shift template.
public struct SyncItem: Equatable, Sendable {
    public var kind: String
    public var id: String
    public var payload: Data
    /// When it was last changed; only meaningful for items that come from the cloud.
    public var modified: Date

    public init(kind: String, id: String, payload: Data, modified: Date = .distantPast) {
        self.kind = kind
        self.id = id
        self.payload = payload
        self.modified = modified
    }

    public var key: String { Self.key(kind: kind, id: id) }
    public static func key(kind: String, id: String) -> String { "\(kind)/\(id)" }

    public static func split(_ key: String) -> (kind: String, id: String)? {
        guard let slash = key.firstIndex(of: "/") else { return nil }
        return (String(key[..<slash]), String(key[key.index(after: slash)...]))
    }
}

/// What the cloud reported since the last time.
public struct SyncRemote: Sendable {
    public var upserts: [SyncItem]
    /// Keys ("kind/id") deleted in the cloud.
    public var deletions: [String]
    /// Whether this is everything in the cloud (no change token), not just what changed. Then an item
    /// that was in step before and is missing now has been deleted there.
    public var isSnapshot: Bool

    public init(upserts: [SyncItem] = [], deletions: [String] = [], isSnapshot: Bool = false) {
        self.upserts = upserts
        self.deletions = deletions
        self.isSnapshot = isSnapshot
    }
}

/// What to change on this device after reading the cloud.
public struct SyncOutcome: Equatable, Sendable {
    public var apply: [SyncItem] = []
    public var remove: [String] = []
}

/// Works out what to upload, download and delete so devices end up with the same items, without
/// touching the network. Each item is judged by a fingerprint of its content: it changed here when
/// the fingerprint differs from the one last seen, and when two devices changed the same item the
/// newer change wins. An edit beats a delete.
public struct SyncEngine: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// Fingerprint of the content as this device last had it.
        public var hash: String
        /// When it last changed, here or in the cloud.
        public var modified: Date
        /// Whether the cloud has exactly this (or has it deleted, for a tombstone).
        public var synced: Bool
        /// Deleted on this device; waiting to be deleted in the cloud.
        public var deleted: Bool
    }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    /// A short stable fingerprint of some data (FNV-1a, 64 bit).
    public static func fingerprint(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    // MARK: 1. What changed on this device

    /// Notes which items are new, changed or gone on this device since the last time.
    public mutating func detect(local: [SyncItem], now: Date = .now) {
        var present = Set<String>()
        for item in local {
            let key = item.key
            present.insert(key)
            let hash = Self.fingerprint(item.payload)
            if let entry = entries[key], !entry.deleted, entry.hash == hash { continue }
            entries[key] = Entry(hash: hash, modified: now, synced: false, deleted: false)
        }
        for (key, entry) in entries where !present.contains(key) && !entry.deleted {
            if entry.synced {
                entries[key] = Entry(hash: entry.hash, modified: now, synced: false, deleted: true)
            } else {
                // Made and removed here before it ever reached the cloud.
                entries[key] = nil
            }
        }
    }

    // MARK: 2. What the cloud says

    /// Takes the cloud's changes and returns what to apply to this device.
    public mutating func merge(_ remote: SyncRemote) -> SyncOutcome {
        var outcome = SyncOutcome()
        var seen = Set<String>()
        for item in remote.upserts {
            let key = item.key
            seen.insert(key)
            let hash = Self.fingerprint(item.payload)
            guard let entry = entries[key] else {
                outcome.apply.append(item)
                entries[key] = Entry(hash: hash, modified: item.modified, synced: true, deleted: false)
                continue
            }
            if entry.deleted {
                // Deleted here, edited elsewhere afterwards: the edit wins.
                if item.modified > entry.modified {
                    outcome.apply.append(item)
                    entries[key] = Entry(hash: hash, modified: item.modified, synced: true, deleted: false)
                }
                continue
            }
            if entry.hash == hash {
                if !entry.synced { entries[key] = Entry(hash: hash, modified: item.modified, synced: true, deleted: false) }
                continue
            }
            // Different content on both sides.
            if entry.synced || item.modified > entry.modified {
                outcome.apply.append(item)
                entries[key] = Entry(hash: hash, modified: item.modified, synced: true, deleted: false)
            }
            // Otherwise this device changed it later, and uploads it.
        }
        for key in remote.deletions {
            guard let entry = entries[key] else { continue }
            if entry.deleted {
                entries[key] = nil
            } else if entry.synced {
                outcome.remove.append(key)
                entries[key] = nil
            }
            // A change not uploaded yet beats a delete, and is uploaded again.
        }
        if remote.isSnapshot {
            for (key, entry) in entries where entry.synced && !entry.deleted && !seen.contains(key) {
                outcome.remove.append(key)
                entries[key] = nil
            }
            // A tombstone for something the cloud no longer has is done.
            for (key, entry) in entries where entry.deleted && !seen.contains(key) { entries[key] = nil }
        }
        return outcome
    }

    /// After applying the cloud's items, takes the content as this device now writes it, so that
    /// a difference in how it is written isn't taken for a change.
    public mutating func rebase(keys: [String], local: [SyncItem]) {
        let byKey = Dictionary(local.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for key in keys {
            guard var entry = entries[key], !entry.deleted, let item = byKey[key] else { continue }
            entry.hash = Self.fingerprint(item.payload)
            entries[key] = entry
        }
    }

    // MARK: 3. What to send

    /// Keys to upload and keys to delete in the cloud.
    public func pending() -> (uploads: [String], deletions: [String]) {
        var uploads: [String] = []
        var deletions: [String] = []
        for (key, entry) in entries where !entry.synced {
            if entry.deleted { deletions.append(key) } else { uploads.append(key) }
        }
        return (uploads.sorted(), deletions.sorted())
    }

    public func modified(_ key: String) -> Date { entries[key]?.modified ?? .now }

    public mutating func uploaded(_ keys: [String]) {
        for key in keys { entries[key]?.synced = true }
    }

    public mutating func deletedInCloud(_ keys: [String]) {
        for key in keys { entries[key] = nil }
    }

    public var syncedCount: Int { entries.values.filter { $0.synced && !$0.deleted }.count }
}

/// Decides, for one setting, whether this device's value or the cloud's wins.
public enum PreferenceMerge {
    public enum Action: Equatable, Sendable { case none, push, pull }

    /// Values are given as fingerprints, nil for "not set".
    /// - Parameters:
    ///   - lastSeen: the value both sides had the last time they were in step.
    ///   - localModified: when this device's value changed.
    ///   - cloudModified: when the cloud's value changed.
    public static func decide(local: String?, cloud: String?, lastSeen: String?,
                              localModified: Date, cloudModified: Date?) -> Action {
        if local == cloud { return .none }
        let localChanged = local != lastSeen
        let cloudChanged = cloud != lastSeen
        if !cloudChanged { return .push }
        if !localChanged { return .pull }
        return (cloudModified ?? .distantPast) > localModified ? .pull : .push
    }
}

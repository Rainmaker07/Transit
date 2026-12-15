import CloudKit
import Foundation
import TransitKit

/// Reads and writes the items in the user's private iCloud database: one record per item, in one zone,
/// with the item compressed in a single field.
struct CloudKitClient {
    static let containerID = "iCloud.de.rainmaker07.transit"
    private static let recordType = "Item"
    /// A record may hold 1 MB in all; leave room for its other fields.
    private static let largestPayload = 900_000

    private let zoneID = CKRecordZone.ID(zoneName: "Flink", ownerName: CKCurrentUserDefaultName)
    private var container: CKContainer { CKContainer(identifier: Self.containerID) }
    private var database: CKDatabase { container.privateCloudDatabase }

    func accountStatus() async throws -> CKAccountStatus {
        try await container.accountStatus()
    }

    func ensureZone() async throws {
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
    }

    struct Changes {
        var remote: SyncRemote
        var token: Data?
    }

    /// Everything that changed since `token`, or everything when there is none.
    func changes(since tokenData: Data?) async throws -> Changes {
        var token = tokenData.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        let isSnapshot = token == nil
        var upserts: [String: SyncItem] = [:]
        var deletions: Set<String> = []
        var more = true
        while more {
            let result = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for (_, modification) in result.modificationResultsByID {
                if let record = try? modification.get().record, let item = Self.item(from: record) { upserts[item.key] = item }
            }
            for deletion in result.deletions { deletions.insert(deletion.recordID.recordName) }
            token = result.changeToken
            more = result.moreComing
        }
        let archived = token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        let remote = SyncRemote(upserts: Array(upserts.values), deletions: Array(deletions.subtracting(upserts.keys)),
                                isSnapshot: isSnapshot)
        return Changes(remote: remote, token: archived)
    }

    static func item(from record: CKRecord) -> SyncItem? {
        guard record.recordType == recordType,
              let (kind, id) = SyncItem.split(record.recordID.recordName),
              let packed = record["payload"] as? Data,
              let data = try? (packed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return SyncItem(kind: kind, id: id, payload: data, modified: record["modified"] as? Date ?? .distantPast)
    }

    struct Sent {
        var saved: [String] = []
        var deleted: [String] = []
        var failed: [String] = []
        var firstError: Error?
    }

    /// Uploads items and deletes records. Keeps going after a failure and says which ones went through.
    func send(_ items: [(key: String, payload: Data, modified: Date)], deleting keys: [String]) async throws -> Sent {
        var sent = Sent()
        var records: [CKRecord] = []
        for item in items {
            guard let packed = try? (item.payload as NSData).compressed(using: .lzfse) as Data, packed.count <= Self.largestPayload else {
                sent.failed.append(item.key)
                continue
            }
            let record = CKRecord(recordType: Self.recordType, recordID: CKRecord.ID(recordName: item.key, zoneID: zoneID))
            record["payload"] = packed
            record["modified"] = item.modified
            records.append(record)
        }
        for chunk in Self.chunks(records, 100) {
            let result = try await database.modifyRecords(saving: chunk, deleting: [], savePolicy: .allKeys, atomically: false)
            for (id, outcome) in result.saveResults {
                switch outcome {
                case .success: sent.saved.append(id.recordName)
                case let .failure(error):
                    sent.failed.append(id.recordName)
                    sent.firstError = sent.firstError ?? error
                }
            }
        }
        for chunk in Self.chunks(keys, 100) {
            let ids = chunk.map { CKRecord.ID(recordName: $0, zoneID: zoneID) }
            let result = try await database.modifyRecords(saving: [], deleting: ids, savePolicy: .allKeys, atomically: false)
            for (id, outcome) in result.deleteResults {
                switch outcome {
                case .success: sent.deleted.append(id.recordName)
                case let .failure(error):
                    // Already gone is as good as deleted.
                    if (error as? CKError)?.code == .unknownItem {
                        sent.deleted.append(id.recordName)
                    } else {
                        sent.failed.append(id.recordName)
                        sent.firstError = sent.firstError ?? error
                    }
                }
            }
        }
        return sent
    }

    private static func chunks<T>(_ array: [T], _ size: Int) -> [[T]] {
        stride(from: 0, to: array.count, by: size).map { Array(array[$0..<min($0 + size, array.count)]) }
    }
}

import Foundation
import TransitKit

/// How items are written for iCloud: the same bytes for the same content on every device.
enum SyncCoding {
    static let tripKind = "trip"
    static let eventKind = "event"
    static let labelKind = "label"
    static let templateKind = "template"

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

/// What this device has to sync, copied out of the stores so that writing it as items, which takes a
/// moment with a long history, can happen off the main thread.
struct SyncSnapshot: Sendable {
    var trips: [TakenTrip]
    var events: [PlannedEvent]
    var labels: [EventLabel]
    /// Empty while they are still the ones Flink came with.
    var templates: [ShiftTemplate]

    func items() -> [SyncItem] {
        let encoder = SyncCoding.encoder()
        func item(_ kind: String, _ id: String, _ value: some Encodable) -> SyncItem? {
            (try? encoder.encode(value)).map { SyncItem(kind: kind, id: id, payload: $0) }
        }
        return trips.compactMap { item(SyncCoding.tripKind, $0.id.uuidString, $0) }
            + events.compactMap { item(SyncCoding.eventKind, $0.id.uuidString, $0) }
            + labels.compactMap { item(SyncCoding.labelKind, $0.id, $0) }
            + templates.compactMap { item(SyncCoding.templateKind, $0.id.uuidString, $0) }
    }

    /// Whether this version of Flink can read an item another device sent.
    static func canRead(_ item: SyncItem) -> Bool {
        switch item.kind {
        case SyncCoding.tripKind: return SyncCoding.decode(TakenTrip.self, from: item.payload) != nil
        case SyncCoding.eventKind: return SyncCoding.decode(PlannedEvent.self, from: item.payload) != nil
        case SyncCoding.labelKind: return SyncCoding.decode(EventLabel.self, from: item.payload) != nil
        case SyncCoding.templateKind: return SyncCoding.decode(ShiftTemplate.self, from: item.payload) != nil
        default: return false
        }
    }
}

extension Notification.Name {
    /// iCloud changed settings, places or commute trips on this device.
    static let preferencesSynced = Notification.Name("flink.preferencesSynced")
}

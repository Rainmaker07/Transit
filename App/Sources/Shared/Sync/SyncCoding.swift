import Foundation

/// How items are written for iCloud: the same bytes for the same content on every device.
enum SyncCoding {
    static let tripKind = "trip"
    static let eventKind = "event"
    static let labelKind = "label"
    static let templateKind = "template"

    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

extension Notification.Name {
    /// iCloud changed settings, places or commute trips on this device.
    static let preferencesSynced = Notification.Name("flink.preferencesSynced")
}

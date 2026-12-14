import Foundation

/// Everything the user made in the app, in one file: settings, places, calendar, commute trips
/// (from the app's preferences) and the trip history and exit corrections (from its files).
/// Keys and tokens live in the Keychain and are never part of it.
public struct AppBackup: Codable, Sendable {
    public static let format = "flink-backup"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var createdAt: Date
    /// The app's preferences as a binary property list.
    public var preferences: Data
    /// File name → contents, from Application Support.
    public var files: [String: Data]

    public init(createdAt: Date = .now, preferences: [String: Any], files: [String: Data]) throws {
        format = Self.format
        version = Self.currentVersion
        self.createdAt = createdAt
        // Only values a property list can hold; anything else is left out rather than failing.
        let clean = preferences.filter { PropertyListSerialization.propertyList($0.value, isValidFor: .binary) }
        self.preferences = try PropertyListSerialization.data(fromPropertyList: clean, format: .binary, options: 0)
        self.files = files
    }

    public enum BackupError: LocalizedError {
        case notABackup
        case newerVersion(Int)

        public var errorDescription: String? {
            switch self {
            case .notABackup: return "This file isn't a Flink backup."
            case let .newerVersion(v): return "This backup was made by a newer Flink (format \(v)). Update Flink first."
            }
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> AppBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(AppBackup.self, from: data), backup.format == format else {
            throw BackupError.notABackup
        }
        guard backup.version <= currentVersion else { throw BackupError.newerVersion(backup.version) }
        return backup
    }

    public func preferenceValues() throws -> [String: Any] {
        (try PropertyListSerialization.propertyList(from: preferences, format: nil) as? [String: Any]) ?? [:]
    }

    /// Only plain file names, so a crafted backup can't write outside the app's folder.
    public var safeFiles: [String: Data] {
        files.filter { name, _ in
            !name.isEmpty && !name.contains("/") && !name.contains("\\") && name != "." && name != ".." && !name.hasPrefix(".")
        }
    }
}

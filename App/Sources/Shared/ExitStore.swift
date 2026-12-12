import Foundation
import Observation
import TransitKit

/// Platform exit layouts: the ones bundled with the app plus the ones the user records.
@MainActor
@Observable
final class ExitStore {
    private(set) var bundled: [PlatformExitInfo] = []
    private(set) var userEntries: [PlatformExitInfo] = []
    var loadError: String?
    /// Credit line for the bundled data.
    private(set) var attribution: String?
    /// When the bundled data was generated.
    private(set) var generatedAt: Date?

    /// Exits the user picked in the history, keyed by platform and onward direction.
    private(set) var preferences: [String: String] = [:]
    private let preferencesKey = "exitPreferences"

    /// Corrections the user made, by platform id, to suggest fixes to OpenStreetMap.
    private(set) var corrections: [String: ExitCorrections] = [:]
    private let correctionsKey = "exitCorrections"

    /// Platforms from OpenStreetMap the user corrected several times, with what they found.
    var fixSuggestions: [(platform: PlatformExitInfo, corrections: ExitCorrections)] {
        corrections.values
            .filter(\.isWorthSuggesting)
            .sorted { $0.lastAt > $1.lastAt }
            .compactMap { correction in
                guard let original = bundled.first(where: { $0.id == correction.platformId }),
                      OSMFix.isFromOpenStreetMap(original) else { return nil }
                return (original, correction)
            }
    }

    /// Counts a correction of a platform.
    func recordCorrection(platformId: String, notes: [String]) {
        guard bundled.contains(where: { $0.id == platformId }) else { return }
        var entry = corrections[platformId] ?? ExitCorrections(platformId: platformId)
        entry.add(notes)
        corrections[platformId] = entry
        persistCorrections()
    }

    /// The user sent the note, or doesn't want to.
    func markFixHandled(platformId: String) {
        corrections[platformId]?.handled = true
        persistCorrections()
    }

    private func persistCorrections() {
        if let data = try? JSONEncoder().encode(corrections) {
            UserDefaults.standard.set(data, forKey: correctionsKey)
        }
    }

    var database: ExitDatabase {
        var database = ExitDatabase(platforms: all, attribution: attribution)
        database.preferences = preferences
        return database
    }
    /// The user's entries, then bundled platforms the user hasn't corrected.
    var all: [PlatformExitInfo] {
        let corrected = Set(userEntries.map(\.id))
        return userEntries + bundled.filter { !corrected.contains($0.id) }
    }

    private let fileURL: URL = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return directory.appendingPathComponent("user_platform_exits.json")
    }()

    init() {
        if let url = Bundle.main.url(forResource: "platform_exits", withExtension: "json") {
            do {
                let database = try ExitDatabase.load(from: Data(contentsOf: url))
                bundled = database.platforms
                attribution = database.attribution
                generatedAt = database.generatedAt
            } catch {
                loadError = "Could not read bundled exit data: \(error.localizedDescription)"
            }
        }
        if let data = try? Data(contentsOf: fileURL),
           let entries = try? JSONDecoder().decode([PlatformExitInfo].self, from: data) {
            userEntries = entries
        }
        preferences = UserDefaults.standard.dictionary(forKey: preferencesKey) as? [String: String] ?? [:]
        if let data = UserDefaults.standard.data(forKey: correctionsKey),
           let saved = try? JSONDecoder().decode([String: ExitCorrections].self, from: data) {
            corrections = saved
        }
    }

    /// Remembers the exit to recommend next time for this platform and onward direction.
    func setPreferredExit(_ exitId: String?, for key: String) {
        preferences[key] = exitId
        UserDefaults.standard.set(preferences, forKey: preferencesKey)
    }

    func platform(id: String) -> PlatformExitInfo? {
        all.first { $0.id == id }
    }

    func save(_ info: PlatformExitInfo) {
        var info = info
        info.userContributed = true
        if let original = bundled.first(where: { $0.id == info.id }) {
            let notes = OSMFix.differences(original: original, corrected: info)
            if !notes.isEmpty { recordCorrection(platformId: info.id, notes: notes) }
        }
        if let index = userEntries.firstIndex(where: { $0.id == info.id }) {
            userEntries[index] = info
        } else {
            userEntries.insert(info, at: 0)
        }
        persist()
    }

    func delete(_ info: PlatformExitInfo) {
        userEntries.removeAll { $0.id == info.id }
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(userEntries).write(to: fileURL, options: .atomic)
        } catch {
            loadError = "Could not save exit data: \(error.localizedDescription)"
        }
    }

    /// The user's entries as JSON, for sharing or contributing back to the bundled data.
    func exportUserEntries() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(userEntries) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}

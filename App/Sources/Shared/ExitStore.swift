import Foundation
import Observation
import TransitKit

/// Platform exit layouts: the ones bundled with the app plus the ones the user records.
@MainActor
@Observable
final class ExitStore {
    private(set) var bundled: [PlatformExitInfo] = [] { didSet { cachedDatabase = nil } }
    private(set) var userEntries: [PlatformExitInfo] = [] { didSet { cachedDatabase = nil } }
    @ObservationIgnored private var cachedDatabase: ExitDatabase? { didSet { if cachedDatabase == nil { revision &+= 1 } } }
    /// Changes whenever the exit data or preferences do, for views that keep results worked out from them.
    @ObservationIgnored private(set) var revision = 0
    var loadError: String?
    /// Credit line for the bundled data.
    private(set) var attribution: String?
    /// When the bundled data was generated.
    private(set) var generatedAt: Date?

    /// Exits the user picked in the history, keyed by platform and onward direction.
    private(set) var preferences: [String: String] = [:] { didSet { cachedDatabase = nil } }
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

    /// Built once and kept until the entries or preferences change: views ask for it on every redraw.
    var database: ExitDatabase {
        // Read the stored values so views still update when they change.
        _ = (bundled.count, userEntries.count, preferences.count)
        if let cachedDatabase { return cachedDatabase }
        var database = ExitDatabase(platforms: all, attribution: attribution)
        database.preferences = preferences
        cachedDatabase = database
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

    /// The store the app uses, for trips started from the watch.
    static weak var shared: ExitStore?

    init() {
        defer { Self.shared = self }
        // The bundled file is large: read it off the main thread so the app opens without waiting.
        Task { [weak self] in
            let result: Result<ExitDatabase, Error>? = await Task.detached(priority: .userInitiated) {
                guard let url = Bundle.main.url(forResource: "platform_exits", withExtension: "json") else { return nil }
                return Result { try ExitDatabase.load(from: Data(contentsOf: url)) }
            }.value
            guard let self, let result else { return }
            switch result {
            case let .success(database):
                self.bundled = database.platforms
                self.attribution = database.attribution
                self.generatedAt = database.generatedAt
            case let .failure(error):
                self.loadError = "Could not read bundled exit data: \(error.localizedDescription)"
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

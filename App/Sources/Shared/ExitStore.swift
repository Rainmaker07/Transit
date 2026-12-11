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

    var database: ExitDatabase { ExitDatabase(platforms: userEntries + bundled) }
    var all: [PlatformExitInfo] { userEntries + bundled }

    private let fileURL: URL = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return directory.appendingPathComponent("user_platform_exits.json")
    }()

    init() {
        if let url = Bundle.main.url(forResource: "platform_exits", withExtension: "json") {
            do {
                bundled = try ExitDatabase.load(from: Data(contentsOf: url)).platforms
            } catch {
                loadError = "Could not read bundled exit data: \(error.localizedDescription)"
            }
        }
        if let data = try? Data(contentsOf: fileURL),
           let entries = try? JSONDecoder().decode([PlatformExitInfo].self, from: data) {
            userEntries = entries
        }
    }

    func save(_ info: PlatformExitInfo) {
        var info = info
        info.userContributed = true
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

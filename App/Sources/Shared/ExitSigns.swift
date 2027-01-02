import Foundation

/// The streets each exit leads to, as VBB names the station entrances. Made by
/// scripts/exits/vbb_signs.py, and kept apart from the exits so a correction of one leaves them be.
enum ExitSigns {
    private struct File: Decodable { var signs: [String: [String]] }

    private static let byExit: [String: [String]] = {
        guard let url = Bundle.main.url(forResource: "exit_signs", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.signs
    }()

    static func streets(for exitId: String) -> [String] { byExit[exitId] ?? [] }
}

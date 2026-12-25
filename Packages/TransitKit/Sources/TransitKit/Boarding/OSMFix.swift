import Foundation

/// What the user corrected on one platform, to suggest a fix to OpenStreetMap once it adds up.
public struct ExitCorrections: Codable, Hashable, Sendable {
    public var platformId: String
    /// How often the user corrected this platform: edits of its exits, and exits picked over the advice.
    public var count: Int
    /// What the corrections say, newest last, without repeats.
    public var notes: [String]
    public var lastAt: Date
    /// Set once the user sent the note, or chose not to.
    public var handled: Bool

    public init(platformId: String, count: Int = 0, notes: [String] = [], lastAt: Date = .now, handled: Bool = false) {
        self.platformId = platformId
        self.count = count
        self.notes = notes
        self.lastAt = lastAt
        self.handled = handled
    }

    /// Adds one correction; notes replace older ones about the same exit.
    public mutating func add(_ newNotes: [String], at date: Date = .now) {
        count += 1
        lastAt = date
        for note in newNotes {
            notes.removeAll { $0 == note }
            notes.append(note)
        }
        if notes.count > 12 { notes.removeFirst(notes.count - 12) }
    }

    /// Several corrections, with something to say, not yet handled.
    public var isWorthSuggesting: Bool { !handled && count >= OSMFix.threshold && !notes.isEmpty }
}

public enum OSMFix {
    /// Corrections before Flink suggests a fix.
    public static let threshold = 3

    /// Whether the platform's data came from OpenStreetMap, so a fix there helps.
    public static func isFromOpenStreetMap(_ platform: PlatformExitInfo) -> Bool {
        platform.source?.localizedCaseInsensitiveContains("openstreetmap") ?? false
    }

    /// How the user's version of a platform differs from the imported one, in plain words for a mapper.
    public static func differences(original: PlatformExitInfo, corrected: PlatformExitInfo) -> [String] {
        var notes: [String] = []
        let towards = original.towardsLabel
        func percent(_ position: Double) -> Int { Int((position * 100).rounded()) }
        for exit in original.exits {
            guard let now = corrected.exits.first(where: { $0.id == exit.id }) else {
                notes.append("The exit \"\(exit.name)\" (\(phrase(exit.kind))) isn't there or is closed.")
                continue
            }
            if now.name != exit.name {
                notes.append("The exit mapped as \"\(exit.name)\" is signed \"\(now.name)\".")
            }
            if now.kind != exit.kind {
                notes.append("\"\(now.name)\" is \(phrase(now.kind)), not \(phrase(exit.kind)).")
            }
            if now.kind == .escalator, let run = now.escalator, run != exit.escalator {
                notes.append("The escalator \"\(now.name)\" \(run == .leaving ? "runs away from the platform" : "only runs towards the platform").")
            }
            if abs(now.position - exit.position) >= 0.1 {
                notes.append("\"\(now.name)\" leaves the platform about \(percent(now.position))% of the way towards \(towards), not \(percent(exit.position))%.")
            }
            let added = now.leadsTo.filter { !exit.leadsTo.contains($0) }
            if !added.isEmpty {
                notes.append("\"\(now.name)\" leads to \(added.joined(separator: ", ")).")
            }
            let transfers = now.transfers.filter { !exit.transfers.contains($0) }
            if !transfers.isEmpty {
                notes.append("\"\(now.name)\" is the way to the \(transfers.joined(separator: ", ")).")
            }
        }
        for exit in corrected.exits where !original.exits.contains(where: { $0.id == exit.id }) {
            notes.append("Missing exit: \"\(exit.name)\", \(phrase(exit.kind)) about \(percent(exit.position))% of the way towards \(towards).")
        }
        return notes
    }

    /// The user picked another exit than Flink advised, for the way on after the train.
    public static func preferenceNote(chosen: PlatformExit, advised: PlatformExit?, onward: String) -> String {
        let way: String
        if onward.hasPrefix("line:") {
            way = "to change to the \(onward.dropFirst(5))"
        } else if onward.hasPrefix("to:") {
            way = "towards \(onward.dropFirst(3))"
        } else {
            way = "to leave the station"
        }
        if let advised, advised.id != chosen.id {
            return "\"\(chosen.name)\" is the better exit \(way), not \"\(advised.name)\"."
        }
        return "\"\(chosen.name)\" is the exit \(way)."
    }

    /// The text of an OpenStreetMap note.
    public static func noteText(platform: PlatformExitInfo, notes: [String]) -> String {
        let lines = platform.lines.joined(separator: ", ")
        var text = "Platform exits at \(platform.stationName)"
        if !lines.isEmpty { text += " (\(lines))" }
        if !platform.platformRefs.isEmpty { text += ", platform \(platform.platformRefs.joined(separator: "/"))" }
        text += ":\n"
        text += notes.map { "- \($0)" }.joined(separator: "\n")
        text += "\n\nSeen by a traveller on several trips. Positions are along the platform, measured from the end away from \(platform.towardsLabel)."
        return text
    }

    /// Opens a new note at the platform on openstreetmap.org.
    public static func noteURL(at coordinate: Coordinate?) -> URL {
        guard let coordinate else { return URL(string: "https://www.openstreetmap.org/note/new")! }
        let lat = String(format: "%.6f", coordinate.latitude)
        let lon = String(format: "%.6f", coordinate.longitude)
        return URL(string: "https://www.openstreetmap.org/note/new?lat=\(lat)&lon=\(lon)#map=19/\(lat)/\(lon)")!
    }

    /// "stairs", "an escalator", "a lift", "a ramp".
    private static func phrase(_ kind: ExitKind) -> String {
        switch kind {
        case .stairs: return "stairs"
        case .escalator: return "an escalator"
        case .elevator: return "a lift"
        case .ramp: return "a ramp"
        }
    }
}

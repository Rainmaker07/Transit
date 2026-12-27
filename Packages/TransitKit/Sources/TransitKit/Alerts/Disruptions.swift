import Foundation

extension Remark {
    /// A disruption: works, a closed station, a replacement bus, a fault.
    public var isDisruption: Bool { type == "warning" }

    /// The short line to show; the summary, else the first sentence of the text.
    public var headline: String? {
        if let summary = Self.plain(summary), !summary.isEmpty { return summary }
        guard let text = Self.plain(text), !text.isEmpty else { return nil }
        if let end = text.firstIndex(where: { ".!\n".contains($0) }), text.distance(from: text.startIndex, to: end) > 12 {
            return String(text[...end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// The full text without HTML.
    public var plainText: String? { Self.plain(text) }

    /// Strips tags and the common entities the timetable puts in remarks.
    static func plain(_ string: String?) -> String? {
        guard let string else { return nil }
        // Most remarks are plain words, and boards ask for the same few on every redraw.
        guard string.contains(where: { $0 == "<" || $0 == "&" }) else { return string.trimmingCharacters(in: .whitespacesAndNewlines) }
        return plainTexts.value(for: string, make: strip)
    }

    private static let plainTexts = TextCache(limit: 2_000)

    private static func strip(_ html: String) -> String {
        var string = html.replacingOccurrences(of: "<br ?/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        string = string.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&nbsp;", " "), ("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">")] {
            string = string.replacingOccurrences(of: entity, with: character)
        }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One disruption notice and the lines it affects.
public struct Disruption: Hashable, Identifiable, Sendable {
    public var headline: String
    public var text: String?
    /// Names of the affected lines, as they appear in the connection.
    public var lines: [String]

    /// Many notices share a headline ("Elevator out of service"); the text tells which one it is.
    public var id: String { "\(headline)\n\(text ?? "")" }

    public init(headline: String, text: String? = nil, lines: [String] = []) {
        self.headline = headline
        self.text = text
        self.lines = lines
    }

    /// The text is worth showing when it says more than the headline.
    public var details: String? {
        guard let text, text != headline, text.count > headline.count else { return nil }
        return text
    }

    /// Disruption remarks of several rides or departures, one entry per notice.
    public static func collect(_ items: [(Line?, [Remark]?)]) -> [Disruption] {
        var result: [Disruption] = []
        for item in items {
            for remark in item.1 ?? [] where remark.isDisruption {
                guard let headline = remark.headline else { continue }
                let lineName = item.0?.name
                let text = remark.plainText
                if let index = result.firstIndex(where: { $0.headline == headline && $0.text == text }) {
                    if let lineName, !result[index].lines.contains(lineName) { result[index].lines.append(lineName) }
                } else {
                    result.append(Disruption(headline: headline, text: text, lines: lineName.map { [$0] } ?? []))
                }
            }
        }
        return result
    }
}

extension Leg {
    public var disruptions: [Disruption] { Disruption.collect([(line, remarks)]) }
}

extension Journey {
    /// Every disruption on the rides of the journey, each once.
    public var disruptions: [Disruption] { Disruption.collect(transitLegs.map { ($0.line, $0.remarks) }) }
}

extension Departure {
    public var disruptions: [Disruption] { Disruption.collect([(line, remarks)]) }
}

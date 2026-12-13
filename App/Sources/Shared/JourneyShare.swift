import Foundation
import TransitKit

/// A trip as plain text for a message: when, which lines, when it arrives and how late it runs.
enum JourneyShare {
    static func text(for journey: Journey) -> String {
        var lines: [String] = []
        let from = journey.legs.first?.origin.name ?? ""
        let to = journey.legs.last?.destination.name ?? ""
        lines.append("\(from) → \(to)")
        lines.append("Leave \(Format.time(journey.departure)), arrive \(Format.time(journey.arrival))\(lateText(journey))")
        for leg in journey.legs where leg.isTransit {
            let line = leg.line?.name ?? ""
            lines.append("\(line) \(Format.time(leg.departure)) \(leg.origin.name) → \(Format.time(leg.arrival)) \(leg.destination.name)")
        }
        if journey.transfers > 0 { lines.append("\(journey.transfers) change\(journey.transfers == 1 ? "" : "s")") }
        return lines.joined(separator: "\n")
    }

    /// " (4 min late)" when the arrival is late by a minute or more.
    static func lateText(_ journey: Journey) -> String {
        guard let delay = journey.legs.last?.arrivalDelay, delay >= 60 else { return "" }
        return " (\(delay / 60) min late)"
    }
}

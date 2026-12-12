import Foundation

/// The last connection of the evening before only night buses are left.
public struct LastTrain: Hashable, Sendable {
    /// The last connection without a night line; nil when it has already gone.
    public var last: Journey?
    /// The first connection that needs a night line, after `last`.
    public var night: Journey

    /// Night lines: buses and trams named N1, N8, N40 and so on.
    public static func isNightLine(_ line: Line?) -> Bool {
        guard let line, line.product == .bus || line.product == .tram || line.product == nil else { return false }
        let name = line.name.replacingOccurrences(of: " ", with: "").uppercased()
        guard name.count >= 2, name.first == "N" else { return false }
        return name.dropFirst().allSatisfy(\.isNumber)
    }

    public static func needsNightLine(_ journey: Journey) -> Bool {
        journey.transitLegs.contains { isNightLine($0.line) }
    }

    /// Finds the switch from regular to night service in a list of connections, if the list shows
    /// one: every connection after the last regular one uses a night line.
    public static func find(in journeys: [Journey]) -> LastTrain? {
        let sorted = journeys
            .filter { $0.plannedDeparture != nil && !$0.legs.contains(where: \.cancelled) }
            .sorted { $0.plannedDeparture! < $1.plannedDeparture! }
        guard let firstNight = sorted.firstIndex(where: needsNightLine) else { return nil }
        // A regular connection after the first night one means the regular service still runs.
        guard !sorted[firstNight...].contains(where: { !needsNightLine($0) }) else { return nil }
        let last = firstNight > 0 ? sorted[firstNight - 1] : nil
        return LastTrain(last: last, night: sorted[firstNight])
    }

    /// Whether to look for the last train at `date`: from 9 pm to 4 am.
    public static func isEvening(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= 21 || hour < 4
    }

    /// A reminder `minutes` before the last connection leaves.
    public func reminder(minutes: Int = 15, destination: String) -> TripAlert? {
        guard let last, let departs = last.departure else { return nil }
        let lines = last.transitLegs.compactMap { $0.line?.name }.joined(separator: " → ")
        return TripAlert(
            id: "lastTrain", kind: .lastTrain, fireDate: departs.addingTimeInterval(-Double(minutes * 60)),
            title: "Last train to \(destination) in \(minutes) min",
            body: "\(lines) leaves \(last.legs.first(where: \.isTransit)?.origin.name ?? "") at \(TimeOfDay(departs).label). After that only night buses."
        )
    }
}

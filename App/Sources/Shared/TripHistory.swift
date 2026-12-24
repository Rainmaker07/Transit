import Foundation
import Observation
import TransitKit

/// Trips the user opened, used to suggest the ones they take often.
@MainActor
@Observable
final class TripHistory {
    struct Entry: Codable, Hashable {
        var from: Place
        var to: Place
        var date: Date
    }

    struct FrequentTrip: Identifiable, Hashable {
        var from: Place
        var to: Place
        var count: Int
        /// e.g. "Weekdays around 18:10"
        var pattern: String
        /// Minutes after midnight at which this trip usually starts.
        var usualMinute: Int
        var id: String { "\(from.id)->\(to.id)" }
    }

    private(set) var entries: [Entry] = [] { didSet { frequentMemo = nil } }
    /// Worked out once per change: Today asks for it several times on every redraw.
    @ObservationIgnored private var frequentMemo: [FrequentTrip]?
    private let key = "tripHistory"
    private let limit = 300

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        }
    }

    func record(from: Place, to: Place, at date: Date = .now) {
        guard from.id != "current-location" || to.id != "current-location" else { return }
        // Opening the same trip twice within 30 minutes counts once.
        if let last = entries.last, last.from.id == from.id, last.to.id == to.id,
           date.timeIntervalSince(last.date) < 30 * 60 { return }
        entries.append(Entry(from: from, to: to, date: date))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Trips taken at least twice, most frequent first.
    var frequent: [FrequentTrip] {
        let entries = entries  // read through observation, so views update
        if let frequentMemo { return frequentMemo }
        let trips = Self.frequentTrips(from: entries)
        frequentMemo = trips
        return trips
    }

    /// The frequent trip whose usual time is next, within the coming three hours.
    func upcoming(now: Date = .now) -> FrequentTrip? {
        let minuteNow = Self.minuteOfDay(now)
        return frequent
            .map { trip -> (FrequentTrip, Int) in
                var delta = trip.usualMinute - minuteNow
                if delta < -30 { delta += 24 * 60 }
                return (trip, delta)
            }
            .filter { $0.1 <= 180 }
            .min { $0.1 < $1.1 }?.0
    }

    static func frequentTrips(from entries: [Entry], calendar: Calendar = .current) -> [FrequentTrip] {
        let groups = Dictionary(grouping: entries) { "\($0.from.id)->\($0.to.id)" }
        return groups.values.compactMap { group -> FrequentTrip? in
            guard group.count >= 2, let latest = group.max(by: { $0.date < $1.date }) else { return nil }
            let minutes = group.map { minuteOfDay($0.date, calendar: calendar) }.sorted()
            let median = minutes[minutes.count / 2]
            let weekdays = Set(group.map { calendar.component(.weekday, from: $0.date) })
            return FrequentTrip(
                from: latest.from,
                to: latest.to,
                count: group.count,
                pattern: "\(dayPattern(weekdays, calendar: calendar)) around \(String(format: "%02d:%02d", median / 60, median % 60))",
                usualMinute: median
            )
        }
        .sorted { $0.count > $1.count }
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// "Weekdays", "Weekends", "Thursdays" or "Often".
    static func dayPattern(_ weekdays: Set<Int>, calendar: Calendar) -> String {
        let weekend: Set<Int> = [1, 7]
        if !weekdays.isEmpty && weekdays.isDisjoint(with: weekend) && weekdays.count >= 2 { return "Weekdays" }
        if !weekdays.isEmpty && weekdays.isSubset(of: weekend) { return "Weekends" }
        if weekdays.count == 1, let day = weekdays.first {
            return calendar.weekdaySymbols[day - 1] + "s"
        }
        return "Often"
    }
}

/// Home and Work, set by the user.
@MainActor
@Observable
final class SavedPlaces {
    private(set) var home: Place?
    private(set) var work: Place?

    init() {
        home = Self.load("savedHome")
        work = Self.load("savedWork")
    }

    /// Reads the saved places again, after iCloud changed them.
    func reload() {
        home = Self.load("savedHome")
        work = Self.load("savedWork")
    }

    func setHome(_ place: Place?) { home = place; Self.store(place, "savedHome") }
    func setWork(_ place: Place?) { work = place; Self.store(place, "savedWork") }

    private static func load(_ key: String) -> Place? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    }

    private static func store(_ place: Place?, _ key: String) {
        if let place, let data = try? JSONEncoder().encode(place) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

/// Moves between tabs, e.g. from a frequent trip on Today to the route search.
@MainActor
@Observable
final class AppRouter {
    enum Tab: Hashable { case today, explore, routes, boards, settings }

    struct PendingTrip: Equatable {
        var id = UUID()
        var from: Place
        var to: Place
    }

    /// A board for the Boards tab to open as soon as it appears, on the tab for this kind of service.
    struct PendingBoard: Equatable {
        var id = UUID()
        var stop: Place
        var kind: BoardKind?
    }

    var tab: Tab = .today
    var pendingBoard: PendingBoard?
    /// A trip for the Routes tab to plan as soon as it appears.
    var pendingTrip: PendingTrip?

    func openBoard(_ stop: Place, kind: BoardKind?) {
        pendingBoard = PendingBoard(stop: stop, kind: kind)
        tab = .boards
    }

    func plan(from: Place, to: Place) {
        pendingTrip = PendingTrip(from: from, to: to)
        tab = .routes
    }
}

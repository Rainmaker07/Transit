import Foundation
import Observation
import TransitKit

/// Trips the user searched for, to list the ones they look up often. A search isn't a trip taken, so
/// the big tile on Today never goes by these.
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

    /// Swaps stops for their current versions, by the old id.
    func replace(_ fixes: [String: Place]) {
        let updated = entries.map { Entry(from: fixes[$0.from.id] ?? $0.from, to: fixes[$0.to.id] ?? $0.to, date: $0.date) }
        guard updated != entries else { return }
        entries = updated
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Trips searched for on at least three different days lately, most frequent first.
    var frequent: [FrequentTrip] {
        let entries = entries  // read through observation, so views update
        if let frequentMemo { return frequentMemo }
        let trips = Self.frequentTrips(from: entries)
        frequentMemo = trips
        return trips
    }

    static func frequentTrips(from entries: [Entry], now: Date = .now, calendar: Calendar = .current) -> [FrequentTrip] {
        let lately = entries.filter { $0.date > now.addingTimeInterval(-90 * 86_400) }
        let groups = Dictionary(grouping: lately) { "\($0.from.id)->\($0.to.id)" }
        return groups.values.compactMap { group -> FrequentTrip? in
            guard Set(group.map { calendar.startOfDay(for: $0.date) }).count >= 3, let latest = group.max(by: { $0.date < $1.date }) else { return nil }
            let minutes = group.map { minuteOfDay($0.date, calendar: calendar) }.sorted()
            let median = minutes[minutes.count / 2]
            let weekdays = Set(group.map { calendar.component(.weekday, from: $0.date) })
            return FrequentTrip(
                from: latest.from,
                to: latest.to,
                count: group.count,
                pattern: "\(dayPattern(weekdays, calendar: calendar)) around \(String(format: "%02d:%02d", median / 60, median % 60))"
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

/// Home, Work and favourite stops, set by the user.
@MainActor
@Observable
final class SavedPlaces {
    private(set) var home: Place?
    private(set) var work: Place?
    /// Stops starred on their board, in the order the user put them.
    private(set) var favourites: [Place] = []

    init() {
        reload()
    }

    /// Reads the saved places again, after iCloud changed them.
    func reload() {
        home = Self.load("savedHome", Place.self)
        work = Self.load("savedWork", Place.self)
        favourites = Self.load("favouriteStops", [Place].self) ?? []
    }

    // MARK: Favourite stops

    func isFavourite(_ stop: Place) -> Bool { favourites.contains { StopID.same($0.id, stop.id) } }

    func toggleFavourite(_ stop: Place) {
        if isFavourite(stop) {
            favourites.removeAll { StopID.same($0.id, stop.id) }
        } else if stop.isStop {
            var stop = stop
            // How far it was when it was found says nothing later.
            stop.distance = nil
            favourites.append(stop)
        }
        Self.store(favourites, "favouriteStops")
    }

    func moveFavourites(from source: IndexSet, to target: Int) {
        favourites.move(fromOffsets: source, toOffset: target)
        Self.store(favourites, "favouriteStops")
    }

    /// Swaps stops for their current versions, by the old id.
    func replace(_ fixes: [String: Place]) {
        if let home, let current = fixes[home.id] { setHome(current) }
        if let work, let current = fixes[work.id] { setWork(current) }
        var seen = Set<String>()
        let updated = favourites.map { fixes[$0.id] ?? $0 }.filter { seen.insert($0.id).inserted }
        guard updated != favourites else { return }
        favourites = updated
        Self.store(favourites, "favouriteStops")
    }

    func setHome(_ place: Place?) { home = place; Self.store(place, "savedHome") }
    func setWork(_ place: Place?) { work = place; Self.store(place, "savedWork") }

    private static func load<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func store<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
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
        /// nil when it isn't known: the Routes tab asks for it.
        var from: Place?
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

    func plan(from: Place?, to: Place) {
        pendingTrip = PendingTrip(from: from, to: to)
        tab = .routes
    }
}

import Foundation

/// A week, month or year of the history, summed up: the "wrapped" for your trips.
public struct Recap: Sendable {
    public enum Period: String, CaseIterable, Identifiable, Sendable {
        case week, month, year
        public var id: String { rawValue }
        public var component: Calendar.Component {
            switch self {
            case .week: return .weekOfYear
            case .month: return .month
            case .year: return .year
            }
        }
        public var title: String {
            switch self {
            case .week: return "Week"
            case .month: return "Month"
            case .year: return "Year"
            }
        }
    }

    public var period: Period
    public var interval: DateInterval
    public var trips: Int
    public var rides: Int
    public var timeOnBoard: TimeInterval
    public var kilometres: Double
    public var savedKg: Double
    public var walkedKm: Double
    /// Days with at least one trip, and the days the period spans so far.
    public var activeDays: Int
    public var modes: [TripStats.Count<Product>]
    public var topLine: TripStats.Count<TripStats.LineKey>?
    /// The five most ridden lines.
    public var topLines: [TripStats.Count<TripStats.LineKey>]
    public var topStation: TripStats.Count<String>?
    public var topRoute: TripStats.Count<String>?
    /// Trips per weekday, index 0 = Sunday … 6 = Saturday.
    public var weekdayCounts: [Int]
    /// Weekday (1 = Sunday) with the most trips.
    public var busiestWeekday: Int?
    /// Hour of the day with the most departures.
    public var busiestHour: Int?
    public var longestTrip: TakenTrip?
    /// Total minutes the arrivals were late, over the rides with a recorded delay.
    public var lateMinutes: Int
    public var cancelledRides: Int
    /// Stations ridden to or from for the first time in this period.
    public var newStations: [String]
    /// Trips in the period before, to compare with.
    public var previousTrips: Int

    /// A stretch of the period and the trips in it: a day, or a month of a year.
    public struct Bucket: Hashable, Sendable {
        public var start: Date
        public var trips: Int
    }
    /// Every day of the week or month, or every month of the year, in order.
    public var buckets: [Bucket]

    /// Trips by weekday (index 0 = Sunday) and the hour they set off.
    public var hours: [[Int]]

    public struct Peak: Hashable, Sendable {
        /// 1 = Sunday
        public var weekday: Int
        public var hour: Int
        public var trips: Int
    }
    /// The hour of the week with the most trips.
    public var peak: Peak?

    /// The lines ridden to or from the top station, most used first.
    public var topStationLines: [TripStats.LineKey]

    public struct Delay: Hashable, Sendable {
        public var line: TripStats.LineKey
        public var towards: String
        public var minutes: Int
    }
    /// The three latest arrivals, latest first.
    public var worstDelays: [Delay]

    public var isEmpty: Bool { trips == 0 }

    /// `DateInterval.contains` counts the end too, which already belongs to the next period.
    static func covers(_ interval: DateInterval, _ date: Date) -> Bool { date >= interval.start && date < interval.end }

    public init(trips all: [TakenTrip], period: Period, containing date: Date = .now, calendar: Calendar = .current) {
        self.period = period
        let interval = calendar.dateInterval(of: period.component, for: date)
            ?? DateInterval(start: date, duration: 86_400)
        self.interval = interval
        let mine = all.filter { Self.covers(interval, $0.departure) }
        trips = mine.count
        let rides = mine.flatMap(\.rides)
        self.rides = rides.count
        timeOnBoard = rides.compactMap(\.duration).reduce(0, +)
        let carbon = CarbonSavings.total(mine)
        kilometres = carbon.kilometres
        savedKg = carbon.savedKg
        walkedKm = mine.flatMap(\.legs).filter(\.walking).compactMap(\.distance).reduce(0, +).doubleKm
        activeDays = Set(mine.map { calendar.startOfDay(for: $0.departure) }).count
        let stats = TripStats(trips: mine, now: date, calendar: calendar)
        modes = stats.modes
        topLine = stats.lines.first
        topLines = Array(stats.lines.prefix(5))
        topStation = stats.stations.first
        topRoute = stats.routes.first
        let weekdays = TripStats.ranked(mine.map { calendar.component(.weekday, from: $0.departure) })
        busiestWeekday = weekdays.first?.key
        var perWeekday = [Int](repeating: 0, count: 7)
        for trip in mine { perWeekday[calendar.component(.weekday, from: trip.departure) - 1] += 1 }
        weekdayCounts = perWeekday
        busiestHour = TripStats.ranked(mine.map { calendar.component(.hour, from: $0.departure) }).first?.key
        longestTrip = mine.max { ($0.duration ?? 0) < ($1.duration ?? 0) }
        var late = 0.0
        for ride in rides { if let d = ride.arrivalDelay, d > 0 { late += Double(d) / 60 } }
        lateMinutes = Int(late.rounded())
        worstDelays = Array(rides.compactMap { ride -> Delay? in
            guard let name = ride.lineName, let seconds = ride.arrivalDelay, seconds >= 60 else { return nil }
            let direction = ride.direction.flatMap { $0.isEmpty ? nil : $0 } ?? ride.destination
            return Delay(line: .init(name: name, product: ride.product), towards: StationName.display(direction),
                         minutes: Int((Double(seconds) / 60).rounded()))
        }.sorted { $0.minutes > $1.minutes }.prefix(3))
        if let station = stats.stations.first {
            let key = StationName.key(station.key)
            topStationLines = TripStats.ranked(rides.compactMap { ride -> TripStats.LineKey? in
                guard let name = ride.lineName, [ride.origin, ride.destination].contains(where: { StationName.key($0) == key }) else { return nil }
                return .init(name: name, product: ride.product)
            }).map(\.key)
        } else {
            topStationLines = []
        }
        var perHour = [[Int]](repeating: [Int](repeating: 0, count: 24), count: 7)
        for trip in mine {
            perHour[calendar.component(.weekday, from: trip.departure) - 1][calendar.component(.hour, from: trip.departure)] += 1
        }
        hours = perHour
        var top: Peak?
        for (day, row) in perHour.enumerated() {
            for (hour, count) in row.enumerated() where count > (top?.trips ?? 0) { top = Peak(weekday: day + 1, hour: hour, trips: count) }
        }
        peak = top
        let unit: Calendar.Component = period == .year ? .month : .day
        let perBucket = Dictionary(grouping: mine) { calendar.dateInterval(of: unit, for: $0.departure)?.start ?? $0.departure }
        var list: [Bucket] = []
        var start = interval.start
        while start < interval.end {
            list.append(Bucket(start: start, trips: perBucket[start]?.count ?? 0))
            guard let next = calendar.date(byAdding: unit, value: 1, to: start), next > start else { break }
            // A day can begin at 1:00 where the clocks change at midnight.
            start = calendar.dateInterval(of: unit, for: next)?.start ?? next
        }
        buckets = list
        cancelledRides = rides.filter { $0.cancelled == true }.count
        // First visits: stations in this period that no earlier trip touched.
        let before = Set(all.filter { $0.departure < interval.start }
            .flatMap(\.rides).flatMap { [StationName.key($0.origin), StationName.key($0.destination)] })
        var seen = Set<String>(), fresh: [String] = []
        for trip in mine.sorted(by: { $0.departure < $1.departure }) {
            for ride in trip.rides {
                for name in [ride.origin, ride.destination] {
                    let key = StationName.key(name)
                    if !before.contains(key), seen.insert(key).inserted { fresh.append(name) }
                }
            }
        }
        newStations = fresh
        if let previous = calendar.date(byAdding: period.component, value: -1, to: interval.start),
           let range = calendar.dateInterval(of: period.component, for: previous) {
            previousTrips = all.filter { Self.covers(range, $0.departure) }.count
        } else {
            previousTrips = 0
        }
    }

    /// The trips of the period that contains `date`.
    public static func trips(_ all: [TakenTrip], in period: Period, containing date: Date, calendar: Calendar = .current) -> [TakenTrip] {
        guard let interval = calendar.dateInterval(of: period.component, for: date) else { return [] }
        return all.filter { covers(interval, $0.departure) }
    }

    /// How many periods back from now had trips, newest first (0 is the current one), at most `limit` of them.
    public static func periods(with all: [TakenTrip], period: Period, now: Date = .now, limit: Int = 12,
                               calendar: Calendar = .current) -> [Int] {
        guard let current = calendar.dateInterval(of: period.component, for: now)?.start else { return [] }
        let back = Set(all.compactMap { trip -> Int? in
            guard let start = calendar.dateInterval(of: period.component, for: trip.departure)?.start else { return nil }
            let days = calendar.dateComponents([period.component], from: start, to: current)
            switch period {
            case .week: return days.weekOfYear
            case .month: return days.month
            case .year: return days.year
            }
        })
        return Array(back.filter { $0 >= 0 }.sorted().prefix(limit))
    }
}

private extension Int {
    var doubleKm: Double { Double(self) / 1000 }
}

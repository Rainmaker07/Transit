import Foundation

/// The delays of the user's own rides over time, for the delay history.
public struct DelayRecord: Identifiable, Hashable, Sendable {
    public var id: String
    public var tripId: UUID
    public var date: Date
    public var lineName: String
    public var product: Product?
    public var origin: String
    public var destination: String
    /// Seconds; nil when unknown.
    public var departureDelay: Int?
    public var arrivalDelay: Int?
    public var cancelled: Bool

    /// The delay that counts for the ride: at arrival, else at departure.
    public var delay: Int { arrivalDelay ?? departureDelay ?? 0 }
    public var isLate: Bool { !cancelled && delay >= LineReliability.lateAfter }
    public var delayMinutes: Int { Int((Double(delay) / 60).rounded()) }
}

public enum DelayHistory {
    /// Every ride with a known delay or cancellation, newest first.
    public static func records(_ trips: [TakenTrip]) -> [DelayRecord] {
        var result: [DelayRecord] = []
        for trip in trips {
            for (index, ride) in trip.legs.enumerated() where ride.isTransit {
                guard let line = ride.lineName,
                      ride.arrivalDelay != nil || ride.departureDelay != nil || ride.cancelled == true else { continue }
                result.append(DelayRecord(
                    id: "\(trip.id.uuidString)-\(index)", tripId: trip.id,
                    date: ride.plannedDeparture ?? ride.departure ?? trip.departure,
                    lineName: line, product: ride.product, origin: ride.origin, destination: ride.destination,
                    departureDelay: ride.departureDelay, arrivalDelay: ride.arrivalDelay, cancelled: ride.cancelled == true))
            }
        }
        return result.sorted { $0.date > $1.date }
    }

    public struct Summary: Equatable, Sendable {
        public var rides: Int
        public var onTime: Int
        public var cancelled: Int
        /// Seconds, over rides that ran.
        public var average: Double
        public var median: Int
        public var worst: Int
        public var onTimeShare: Double { rides == 0 ? 0 : Double(onTime) / Double(rides) }
    }

    public static func summary(_ records: [DelayRecord]) -> Summary {
        let ran = records.filter { !$0.cancelled }
        let delays = ran.map(\.delay).sorted()
        return Summary(
            rides: records.count,
            onTime: ran.filter { $0.delay < LineReliability.lateAfter }.count,
            cancelled: records.count - ran.count,
            average: delays.isEmpty ? 0 : Double(delays.reduce(0, +)) / Double(delays.count),
            median: delays.isEmpty ? 0 : delays[delays.count / 2],
            worst: delays.last ?? 0)
    }

    /// Average delay in seconds by hour of the day the ride left, for hours with rides.
    public static func byHour(_ records: [DelayRecord], calendar: Calendar = .current) -> [(hour: Int, average: Double, rides: Int)] {
        let ran = records.filter { !$0.cancelled }
        return Dictionary(grouping: ran) { calendar.component(.hour, from: $0.date) }
            .map { hour, list in (hour, Double(list.map(\.delay).reduce(0, +)) / Double(list.count), list.count) }
            .sorted { $0.hour < $1.hour }
    }

    /// Average delay in seconds by weekday (1 = Sunday … 7 = Saturday), for days with rides.
    public static func byWeekday(_ records: [DelayRecord], calendar: Calendar = .current) -> [(weekday: Int, average: Double, rides: Int)] {
        let ran = records.filter { !$0.cancelled }
        return Dictionary(grouping: ran) { calendar.component(.weekday, from: $0.date) }
            .map { day, list in (day, Double(list.map(\.delay).reduce(0, +)) / Double(list.count), list.count) }
            .sorted { $0.weekday < $1.weekday }
    }

    /// Whether the line got better or worse: the average of the latest rides against the earlier
    /// ones, in seconds (positive: later now). Nil with fewer than 6 rides.
    public static func trend(_ records: [DelayRecord], recent: Int = 5) -> Double? {
        let ran = records.filter { !$0.cancelled }.sorted { $0.date > $1.date }
        guard ran.count >= recent + 1 else { return nil }
        let newer = ran.prefix(recent).map(\.delay)
        let older = ran.dropFirst(recent).map(\.delay)
        func mean(_ list: [Int]) -> Double { Double(list.reduce(0, +)) / Double(list.count) }
        return mean(newer) - mean(older)
    }
}

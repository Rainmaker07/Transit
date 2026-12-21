import Foundation

// MARK: Usual trips

/// A connection the user takes again and again: the same first line from the same stop, to the
/// same place, at about the same time of day.
public struct UsualTrip: Hashable, Identifiable, Sendable {
    public var originId: String
    public var origin: String
    public var destination: String
    public var destinationId: String?
    public var lineName: String
    public var product: Product?
    public var direction: String?
    /// Minutes after midnight the first ride usually leaves, by the timetable.
    public var minute: Int
    /// Weekdays it was taken on (1 = Sunday … 7 = Saturday).
    public var weekdays: Set<Int>
    public var count: Int
    public var id: String { "\(originId)|\(lineName)|\(destination)|\(minute)" }

    /// "07:45".
    public var time: String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// Whether the user takes it on this day: on weekdays for a weekday trip, at weekends for a weekend one.
    public func runs(on date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.component(.weekday, from: date)
        if weekdays.contains(day) { return true }
        let weekend: Set<Int> = [1, 7]
        let isWeekend = weekend.contains(day)
        return weekdays.contains { weekend.contains($0) == isWeekend } && weekdays.count >= 2
    }

    /// Today's (or tomorrow's) usual departure after `now`, by the timetable.
    public func next(after now: Date, calendar: Calendar = .current) -> Date? {
        for offset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) else { continue }
            if date > now.addingTimeInterval(-10 * 60), runs(on: date, calendar: calendar) { return date }
        }
        return nil
    }
}

public enum UsualTrips {
    /// Taken this often before it counts as usual.
    public static let minimumCount = 3
    /// Departures this close together count as the same usual time.
    public static let window = 20

    public static func find(in trips: [TakenTrip], calendar: Calendar = .current) -> [UsualTrip] {
        struct Sample { var trip: TakenTrip; var minute: Int }
        var groups: [String: [Sample]] = [:]
        for trip in trips {
            guard let first = trip.rides.first, let originId = first.originId, let line = first.lineName,
                  let leaves = first.plannedDeparture ?? first.departure else { continue }
            let key = "\(originId)|\(line)|\(trip.rides.last?.destination ?? trip.destination)"
            groups[key, default: []].append(Sample(trip: trip, minute: minuteOfDay(leaves, calendar: calendar)))
        }
        var result: [UsualTrip] = []
        for samples in groups.values {
            // Split each route by time of day: morning and evening trips on the same line are different habits.
            for cluster in clusters(samples.map(\.minute).sorted()) where cluster.count >= minimumCount {
                let members = samples.filter { cluster.contains($0.minute) }
                guard let latest = members.max(by: { $0.trip.departure < $1.trip.departure })?.trip,
                      let ride = latest.rides.first, let originId = ride.originId, let line = ride.lineName else { continue }
                result.append(UsualTrip(
                    originId: originId,
                    origin: ride.origin,
                    destination: latest.rides.last?.destination ?? latest.destination,
                    destinationId: latest.rides.last?.destinationId,
                    lineName: line,
                    product: ride.product,
                    direction: ride.direction,
                    minute: cluster[cluster.count / 2],
                    weekdays: Set(members.map { calendar.component(.weekday, from: $0.trip.departure) }),
                    count: members.count
                ))
            }
        }
        return result.sorted { $0.count != $1.count ? $0.count > $1.count : $0.minute < $1.minute }
    }

    /// The usual trip due next, from 10 minutes ago to `within` minutes ahead.
    public static func due(_ usual: [UsualTrip], at now: Date, within: Int = 90,
                           calendar: Calendar = .current) -> (trip: UsualTrip, at: Date)? {
        usual.compactMap { trip -> (UsualTrip, Date)? in
            guard let date = trip.next(after: now, calendar: calendar),
                  date.timeIntervalSince(now) <= Double(within * 60) else { return nil }
            return (trip, date)
        }
        .min { $0.1 < $1.1 }
        .map { (trip: $0.0, at: $0.1) }
    }

    /// The departure of the usual line closest to its usual time.
    public static func match(_ trip: UsualTrip, at time: Date, in departures: [Departure]) -> Departure? {
        departures
            .filter { departure in
                guard let name = departure.line?.name,
                      PlatformExitInfo.normalizeLine(name) == PlatformExitInfo.normalizeLine(trip.lineName) else { return false }
                if let wanted = trip.direction, let direction = departure.direction {
                    return NameMatch.same(wanted, direction) || wanted == direction
                }
                return true
            }
            .min { a, b in
                abs((a.plannedWhen ?? a.when ?? .distantPast).timeIntervalSince(time))
                    < abs((b.plannedWhen ?? b.when ?? .distantPast).timeIntervalSince(time))
            }
            .flatMap { abs(($0.plannedWhen ?? $0.when ?? .distantPast).timeIntervalSince(time)) <= 10 * 60 ? $0 : nil }
    }

    /// "2 min late", "On time", "Cancelled".
    public static func status(of departure: Departure) -> String {
        if departure.cancelled { return "Cancelled" }
        guard let delay = departure.delay else { return "Scheduled" }
        let minutes = Int((Double(delay) / 60).rounded())
        if minutes >= 1 { return "\(minutes) min late" }
        if minutes <= -1 { return "\(-minutes) min early" }
        return "On time"
    }

    static func clusters(_ minutes: [Int]) -> [[Int]] {
        var result: [[Int]] = []
        for minute in minutes {
            if let last = result.last?.last, minute - last <= window {
                result[result.count - 1].append(minute)
            } else {
                result.append([minute])
            }
        }
        return result
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

// MARK: Reliability

/// How punctual a line was on the user's own rides.
public struct LineReliability: Hashable, Identifiable, Sendable {
    public var lineName: String
    public var product: Product?
    /// Rides with a known delay or cancellation.
    public var rides: Int
    public var onTime: Int
    public var cancelled: Int
    /// Average delay at arrival in seconds, over rides that ran.
    public var averageDelay: TimeInterval
    public var worstDelay: Int
    public var id: String { lineName }

    /// Share of rides that ran less than `LineReliability.lateAfter` late.
    public var onTimeShare: Double { rides == 0 ? 0 : Double(onTime) / Double(rides) }

    /// A ride counts as late from 3 minutes on.
    public static let lateAfter = 180

    /// "92% on time · on average 1 min late".
    public var summary: String {
        var parts = ["\(Int((onTimeShare * 100).rounded()))% on time"]
        let minutes = averageDelay / 60
        if minutes >= 0.5 {
            parts.append("on average \(Int(minutes.rounded())) min late")
        }
        if cancelled > 0 { parts.append("\(cancelled) cancelled") }
        return parts.joined(separator: " · ")
    }

    /// Lines with at least `minimumRides` rides, least reliable first.
    public static func of(_ trips: [TakenTrip], minimumRides: Int = 2) -> [LineReliability] {
        var byLine: [String: [TakenLeg]] = [:]
        for ride in trips.flatMap(\.rides) {
            guard let name = ride.lineName, ride.arrivalDelay != nil || ride.departureDelay != nil || ride.cancelled == true
            else { continue }
            byLine[name, default: []].append(ride)
        }
        return byLine.compactMap { name, rides -> LineReliability? in
            guard rides.count >= minimumRides else { return nil }
            let ran = rides.filter { $0.cancelled != true }
            let delays = ran.map { $0.arrivalDelay ?? $0.departureDelay ?? 0 }
            let onTime = delays.filter { $0 < lateAfter }.count
            return LineReliability(
                lineName: name,
                product: rides.first?.product,
                rides: rides.count,
                onTime: onTime,
                cancelled: rides.count - ran.count,
                averageDelay: delays.isEmpty ? 0 : Double(delays.reduce(0, +)) / Double(delays.count),
                worstDelay: delays.max() ?? 0
            )
        }
        .sorted { $0.onTimeShare != $1.onTimeShare ? $0.onTimeShare < $1.onTimeShare : $0.rides > $1.rides }
    }
}

// MARK: Carbon

/// CO₂ of the user's rides against making the same trips by car, from average emissions per
/// passenger-kilometre (rounded figures of the German Environment Agency, Umweltbundesamt).
public enum CarbonSavings {
    /// Grams CO₂-equivalent per passenger-kilometre.
    public static let car: Double = 166
    public static func grams(for product: Product?) -> Double {
        switch product {
        case .bus: return 83
        case .tram, .subway: return 55
        case .suburban, .regional: return 55
        case .express: return 46
        case .ferry: return 110
        case nil: return 60
        }
    }

    /// Typical speeds, to estimate distances of rides recorded without one, in km/h.
    /// Typical speed in km/h of a kind of vehicle, door to door.
    public static func typicalSpeed(_ product: Product?) -> Double {
        switch product {
        case .bus, .tram: return 18
        case .subway: return 30
        case .suburban: return 38
        case .regional: return 60
        case .express: return 100
        case .ferry: return 12
        case nil: return 25
        }
    }

    /// The ride's distance in metres: recorded, or estimated from its time on board.
    public static func metres(of ride: TakenLeg) -> Double? {
        if let distance = ride.rideDistance { return Double(distance) }
        guard let duration = ride.duration, duration > 0 else { return nil }
        return duration / 3600 * typicalSpeed(ride.product) * 1000
    }

    public struct Total: Hashable, Sendable {
        public var kilometres: Double
        /// Kilograms saved against driving the same distance alone.
        public var savedKg: Double
    }

    public static func total(_ trips: [TakenTrip]) -> Total {
        var km = 0.0, saved = 0.0
        for ride in trips.flatMap(\.rides) where ride.cancelled != true {
            guard let metres = metres(of: ride) else { continue }
            let rideKm = metres / 1000
            km += rideKm
            saved += rideKm * (car - grams(for: ride.product)) / 1000
        }
        return Total(kilometres: km, savedKg: saved)
    }
}

// MARK: Export

public enum HistoryExport {
    /// One line per ride and walk, for a spreadsheet.
    public static func csv(_ trips: [TakenTrip]) -> String {
        let iso = ISO8601DateFormatter()
        func date(_ d: Date?) -> String { d.map { iso.string(from: $0) } ?? "" }
        func field(_ s: String?) -> String {
            let s = s ?? ""
            guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return s }
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var rows = ["trip,trip_departure,from,to,part,kind,line,mode,direction,leg_from,leg_to,departure,planned_departure,arrival,planned_arrival,delay_min,cancelled,distance_m,exit"]
        for trip in trips.sorted(by: { $0.departure < $1.departure }) {
            for (index, leg) in trip.legs.enumerated() {
                let delay = (leg.arrivalDelay ?? leg.departureDelay).map { String(format: "%.0f", Double($0) / 60) } ?? ""
                let distance = leg.walking ? leg.distance : leg.rideDistance
                rows.append([
                    trip.id.uuidString, date(trip.departure), field(trip.origin), field(trip.destination),
                    String(index + 1), leg.walking ? "walk" : "ride", field(leg.lineName), field(leg.product?.displayName),
                    field(leg.direction), field(leg.origin), field(leg.destination),
                    date(leg.departure), date(leg.plannedDeparture), date(leg.arrival), date(leg.plannedArrival),
                    delay, leg.cancelled == true ? "yes" : "", distance.map(String.init) ?? "", field(leg.exitName),
                ].joined(separator: ","))
            }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// The whole history as JSON, the format Flink keeps it in.
    public static func json(_ trips: [TakenTrip]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(trips)) ?? Data("[]".utf8)
    }
}

import Foundation

/// A time of day, e.g. 07:45.
public struct TimeOfDay: Codable, Hashable, Sendable, Comparable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        self.init(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    public var minutesSinceMidnight: Int { hour * 60 + minute }

    /// This time on the day of `date`.
    public func on(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    /// "07:45".
    public var label: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (a: TimeOfDay, b: TimeOfDay) -> Bool { a.minutesSinceMidnight < b.minutesSinceMidnight }
}

/// How the user wants their connection: the knobs the timetable service understands, plus
/// lines to prefer.
public struct ConnectionPreferences: Codable, Hashable, Sendable {
    /// Travel through this stop.
    public var via: Place?
    /// Modes to leave out.
    public var avoid: Set<Product>
    /// At most this many changes; nil for any.
    public var maxTransfers: Int?
    /// Extra minutes at each change.
    public var transferBuffer: Int
    /// Only step-free connections (lifts or ramps everywhere).
    public var stepFree: Bool
    /// Only connections that take bikes.
    public var bike: Bool
    /// Lines to prefer, e.g. ["U8", "M41"]. Connections using them rank first.
    public var preferredLines: [String]
    /// Lines every connection shown must use, e.g. ["S5"]. nil or empty for none.
    public var requiredLines: [String]?
    /// When rain is forecast, connections with less walking in it come first. nil is off.
    public var rainAware: Bool?
    /// Connections like ones taken before come first. nil is on.
    public var learnedFirst: Bool?

    /// When ice or snow is likely, connections with less walking on it come first. nil is off.
    public var winterAware: Bool?

    public var avoidsRain: Bool { rainAware == true }
    public var avoidsIce: Bool { winterAware == true }
    public var putsLearnedFirst: Bool { learnedFirst ?? true }

    public init(
        via: Place? = nil,
        avoid: Set<Product> = [],
        maxTransfers: Int? = nil,
        transferBuffer: Int = 0,
        stepFree: Bool = false,
        bike: Bool = false,
        preferredLines: [String] = [],
        rainAware: Bool? = nil,
        learnedFirst: Bool? = nil,
        winterAware: Bool? = nil,
        requiredLines: [String]? = nil
    ) {
        self.via = via
        self.avoid = avoid
        self.maxTransfers = maxTransfers
        self.transferBuffer = transferBuffer
        self.stepFree = stepFree
        self.bike = bike
        self.preferredLines = preferredLines
        self.rainAware = rainAware
        self.learnedFirst = learnedFirst
        self.winterAware = winterAware
        self.requiredLines = requiredLines
    }

    /// Query parameters for /journeys, apart from the modes to avoid (the client merges those
    /// with its own exclusions).
    public var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let via, via.isStop { items.append(.init(name: "via", value: via.id)) }
        if let maxTransfers { items.append(.init(name: "transfers", value: String(maxTransfers))) }
        if transferBuffer > 0 { items.append(.init(name: "transferTime", value: String(transferBuffer))) }
        if stepFree { items.append(.init(name: "accessibility", value: "complete")) }
        if bike { items.append(.init(name: "bike", value: "true")) }
        return items
    }

    /// How long the options of one search (via stop, modes, change limit, bike) last once they are set.
    public static let searchFilterLifetime: TimeInterval = 60 * 60

    /// Whether any option that belongs to one search is on. The others (step-free, time to change, rain
    /// and ice, preferred lines) describe the traveller and stay.
    public var hasSearchFilters: Bool { via != nil || !avoid.isEmpty || maxTransfers != nil || bike || !mustUse.isEmpty }

    /// The lines every connection must use.
    public var mustUse: [String] { requiredLines ?? [] }

    /// The same preferences with the options of one search cleared.
    public var withoutSearchFilters: ConnectionPreferences {
        var copy = self
        copy.via = nil
        copy.avoid = []
        copy.maxTransfers = nil
        copy.bike = false
        copy.requiredLines = nil
        return copy
    }

    /// What holds for every trip the app looks up by itself (Today, widgets, watch): step-free, time to change, preferred lines.
    public var everyday: ConnectionPreferences { withoutSearchFilters }

    /// Whether `other` has the same options of one search.
    public func sameSearchFilters(as other: ConnectionPreferences) -> Bool {
        via?.id == other.via?.id && avoid == other.avoid && maxTransfers == other.maxTransfers && bike == other.bike
            && mustUse == other.mustUse
    }

    /// These preferences, with the options of one search cleared once they were set longer ago than
    /// `searchFilterLifetime`. Options with no known time are cleared too.
    public func expiringSearchFilters(setAt: Date?, now: Date = .now) -> ConnectionPreferences {
        guard hasSearchFilters else { return self }
        if let setAt, now.timeIntervalSince(setAt) < Self.searchFilterLifetime { return self }
        return withoutSearchFilters
    }

    /// Whether the journey rides every required line (true when none are required). Spaces and case don't matter.
    public func usesRequiredLines(_ journey: Journey) -> Bool {
        guard !mustUse.isEmpty else { return true }
        func key(_ name: String) -> String { name.uppercased().replacingOccurrences(of: " ", with: "") }
        let used = Set(journey.transitLegs.compactMap { $0.line?.name }.map(key))
        return mustUse.allSatisfy { used.contains(key($0)) }
    }

    /// "S5", "S5 and M41", "S5, M41 and 100".
    public var requiredLinesText: String {
        let lines = mustUse
        guard lines.count > 1 else { return lines.first ?? "" }
        return lines.dropLast().joined(separator: ", ") + " and " + lines[lines.count - 1]
    }

    /// Whether the journey uses every preferred line (true when none are set).
    public func usesPreferredLines(_ journey: Journey) -> Bool {
        guard !preferredLines.isEmpty else { return true }
        let used = Set(journey.transitLegs.compactMap { $0.line?.name.uppercased().replacingOccurrences(of: " ", with: "") })
        return preferredLines.allSatisfy { used.contains($0.uppercased().replacingOccurrences(of: " ", with: "")) }
    }
}

/// A trip the user makes on a schedule, e.g. to work on weekdays, leaving at 07:40.
public struct CommutePlan: Codable, Hashable, Identifiable, Sendable {
    public enum Timing: String, Codable, Sendable, CaseIterable {
        /// Leave at `time`.
        case leaveAt
        /// Arrive by `time` (when the shift starts).
        case arriveBy
    }

    public var id: UUID
    public var name: String
    public var from: Place
    public var to: Place
    /// Weekdays as in `Calendar`: 1 = Sunday … 7 = Saturday.
    public var weekdays: Set<Int>
    public var timing: Timing
    public var time: TimeOfDay
    /// Extra days, e.g. a Saturday shift; and days off, e.g. holidays. Both as yyyy-MM-dd.
    public var extraDays: Set<String>
    public var skippedDays: Set<String>
    public var preferences: ConnectionPreferences
    /// Notify this many minutes before leaving, and about delays and disruptions.
    public var alerts: Bool
    public var reminderMinutes: Int
    /// When set, the plan follows the calendar instead of weekdays: it runs for each event with this
    /// label, on `calendarEdge` of the event.
    public var calendarLabelID: String?
    public var calendarEdge: CalendarEdge?
    /// Minutes of margin: arrive this long before the start, or leave this long after the end.
    public var bufferMinutes: Int?

    public enum CalendarEdge: String, Codable, Sendable, CaseIterable {
        /// Get there by the start (to work).
        case start
        /// Leave when it ends (home).
        case end
    }

    public init(
        id: UUID = UUID(),
        name: String,
        from: Place,
        to: Place,
        weekdays: Set<Int> = [2, 3, 4, 5, 6],
        timing: Timing = .leaveAt,
        time: TimeOfDay = TimeOfDay(hour: 7, minute: 30),
        extraDays: Set<String> = [],
        skippedDays: Set<String> = [],
        preferences: ConnectionPreferences = ConnectionPreferences(),
        alerts: Bool = true,
        reminderMinutes: Int = 10,
        calendarLabelID: String? = nil,
        calendarEdge: CalendarEdge? = nil,
        bufferMinutes: Int? = nil
    ) {
        self.calendarLabelID = calendarLabelID
        self.calendarEdge = calendarEdge
        self.bufferMinutes = bufferMinutes
        self.id = id
        self.name = name
        self.from = from
        self.to = to
        self.weekdays = weekdays
        self.timing = timing
        self.time = time
        self.extraDays = extraDays
        self.skippedDays = skippedDays
        self.preferences = preferences
        self.alerts = alerts
        self.reminderMinutes = reminderMinutes
    }

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Whether the plan runs on the day of `date`.
    public func runs(on date: Date, calendar: Calendar = .current) -> Bool {
        let key = Self.dayKey(date, calendar: calendar)
        if skippedDays.contains(key) { return false }
        if extraDays.contains(key) { return true }
        return weekdays.contains(calendar.component(.weekday, from: date))
    }

    public var followsCalendar: Bool { calendarLabelID != nil }

    /// Trips run from the calendar only. A trip from before that, with its own weekdays and time,
    /// now follows the work shifts: to it, before each shift starts.
    public static func followingCalendar(_ plans: [CommutePlan]) -> [CommutePlan] {
        plans.map { plan in
            guard !plan.followsCalendar else { return plan }
            var plan = plan
            plan.calendarLabelID = EventLabel.work.id
            plan.calendarEdge = plan.calendarEdge ?? .start
            plan.bufferMinutes = plan.bufferMinutes ?? 0
            return plan
        }
    }

    /// Leave at, or arrive by: from the calendar edge when following the calendar.
    public var effectiveTiming: Timing {
        guard followsCalendar else { return timing }
        return calendarEdge == .end ? .leaveAt : .arriveBy
    }

    /// Whether the trip due at `due` leaves then (a shift's usual leave time, or home after a shift)
    /// or has to arrive by then.
    public func timing(for due: Date, events: [PlannedEvent]) -> Timing {
        guard followsCalendar, calendarEdge != .end else { return effectiveTiming }
        return events.contains { $0.labelID == calendarLabelID && $0.leaveAt == due && due < $0.start } ? .leaveAt : .arriveBy
    }

    /// The next times the plan is due (its `time` on the days it runs), from `now` on,
    /// including one that started up to `grace` ago. When following the calendar, the due times
    /// come from the events: their start (minus the margin) or their end (plus the margin).
    public func occurrences(after now: Date, count: Int = 3, grace: TimeInterval = 30 * 60,
                            calendar: Calendar = .current, events: [PlannedEvent] = []) -> [Date] {
        if let labelID = calendarLabelID {
            let margin = TimeInterval((bufferMinutes ?? 0) * 60)
            let due = events
                .filter { $0.labelID == labelID && !$0.allDay }
                .map { event -> Date in
                    if calendarEdge == .end { return event.end.addingTimeInterval(margin) }
                    // The time you usually leave, when the shift has one; else arrive a margin before the start.
                    return event.leaveAt.flatMap { $0 < event.start ? $0 : nil } ?? event.start.addingTimeInterval(-margin)
                }
                .filter { $0 >= now.addingTimeInterval(-grace) && !skippedDays.contains(Self.dayKey($0, calendar: calendar)) }
                .sorted()
            return Array(due.prefix(count))
        }
        var result: [Date] = []
        var day = calendar.startOfDay(for: now)
        for _ in 0..<60 where result.count < count {
            if runs(on: day, calendar: calendar) {
                let due = time.on(day, calendar: calendar)
                if due >= now.addingTimeInterval(-grace) { result.append(due) }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }

    /// The connection to take from a search for `due`: one using the preferred lines if there is
    /// one, then the one leaving soonest after `due` (leave at), or arriving latest before it
    /// (arrive by). Cancelled connections are skipped.
    public func pick(from journeys: [Journey], due: Date, timing: Timing? = nil) -> Journey? {
        let usable = journeys.filter { journey in !journey.legs.contains(where: \.cancelled) }
        let preferred = usable.filter(preferences.usesPreferredLines)
        let pool = preferred.isEmpty ? usable : preferred
        switch timing ?? effectiveTiming {
        case .leaveAt:
            let leaving = pool.filter { ($0.plannedDeparture ?? .distantPast) >= due.addingTimeInterval(-60) }
            return leaving.min { ($0.plannedDeparture ?? .distantFuture) < ($1.plannedDeparture ?? .distantFuture) }
                ?? pool.first
        case .arriveBy:
            let inTime = pool.filter { ($0.plannedArrival ?? .distantFuture) <= due }
            return inTime.max { ($0.plannedArrival ?? .distantPast) < ($1.plannedArrival ?? .distantPast) }
                ?? pool.first
        }
    }
}

extension String {
    /// "You will…" as "you will…", to go on after a colon.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension Journey {
    /// When the journey leaves according to the timetable, ignoring delays.
    public var plannedDeparture: Date? { legs.first?.plannedDeparture ?? legs.first?.departure }
    public var plannedArrival: Date? { legs.last?.plannedArrival ?? legs.last?.arrival }
}

/// A change between two rides where the time is short for the user's walking speed.
public struct TightChange: Hashable, Sendable {
    /// Index of the ride after the change.
    public var nextLegIndex: Int
    /// Seconds available between arriving and the next departure.
    public var available: TimeInterval
    /// Seconds the user needs: the walk at their speed plus their buffer.
    public var needed: TimeInterval
    public var station: String

    public var shortBy: TimeInterval { needed - available }
}

public enum ChangeCheck {
    /// Changes where the walk at `speed` takes longer than the timetable allows, or less time is left
    /// than the `buffer` minutes asked for as a minimum.
    /// - Parameter platformTime: seconds from the doors to the exit after a ride, by its leg index
    ///   (see `PlatformWalk.platformTimes`), added to the walk of the change that follows.
    public static func tightChanges(in journey: Journey, speed: WalkingSpeed, buffer: Int = 0,
                                    platformTime: [Int: TimeInterval] = [:]) -> [TightChange] {
        var result: [TightChange] = []
        let legs = journey.legs
        var lastRide: Int?
        var walked: Double = 0
        for (index, leg) in legs.enumerated() {
            if leg.isTransit {
                if let previous = lastRide,
                   let arrived = legs[previous].arrival ?? legs[previous].plannedArrival,
                   let leaves = leg.departure ?? leg.plannedDeparture {
                    let available = leaves.timeIntervalSince(arrived)
                    let needed = max(speed.duration(forMeters: walked) + (platformTime[previous] ?? 0), Double(buffer * 60))
                    if needed > available + 15 {
                        result.append(TightChange(nextLegIndex: index, available: available, needed: needed,
                                                  station: leg.origin.name))
                    }
                }
                lastRide = index
                walked = 0
            } else if leg.walking {
                walked += Double(leg.distance ?? 0)
            }
        }
        return result
    }
}

/// What changed for a planned commute trip, worth a notification.
public struct CommuteAlert: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case cancelled, delayed, disruption, tightChange, weather, late
    }

    public var kind: Kind
    public var title: String
    public var body: String
    /// Minutes late, for a delay: it is told again when it has grown.
    public var minutes: Int?
    /// Tells one alert of a kind from another on the same day, e.g. the departure that is cancelled.
    public var tag: String?

    public init(kind: Kind, title: String, body: String, minutes: Int? = nil, tag: String? = nil) {
        self.kind = kind
        self.title = title
        self.body = body
        self.minutes = minutes
        self.tag = tag
    }

    /// A delay counts as news again once it is this many minutes longer than the last one told.
    public static let delayStep = 5

    /// Whether to send this alert, given the keys of those already sent for the same trip and day.
    /// - Returns: the key to remember it by, or nil when it was told already.
    public func keyToSend(prefix: String, sent: Set<String>) -> String? {
        let base = "\(prefix)|\(kind.rawValue)"
        if let minutes {
            // Without a number: sent by an earlier version of the app.
            if sent.contains(base) { return nil }
            let told = sent.filter { $0.hasPrefix(base + "|") }.compactMap { Int($0.dropFirst(base.count + 1)) }.max()
            if let told, minutes < told + Self.delayStep { return nil }
            return "\(base)|\(minutes)"
        }
        let key = tag.map { "\(base)|\($0)" } ?? base
        return sent.contains(key) ? nil : key
    }

    /// The connection a plan was going to take is cancelled, and another one takes its place, or none.
    public static func replaced(_ plan: CommutePlan, lost: Journey, by found: Journey?) -> CommuteAlert {
        let line = lost.transitLegs.first(where: \.cancelled)?.line?.name ?? "A ride"
        let was = time(lost.plannedDeparture)
        var body = "Your \(was) connection to \(plan.to.name) doesn't run."
        if let found {
            let lines = found.transitLegs.compactMap { $0.line?.name }.joined(separator: " → ")
            body += " Leave at \(time(found.plannedDeparture)) instead\(lines.isEmpty ? "" : " with \(lines)"), arriving at \(time(found.arrival))."
        } else {
            body += " Open Flink for another one."
        }
        return CommuteAlert(kind: .cancelled, title: "\(plan.name): \(line) is cancelled", body: body, tag: was)
    }

    /// Compares what the timetable says now with the plan. `minDelay` minutes and more count.
    /// - Parameter arriveBy: when to be there, for a trip planned that way.
    public static func check(_ plan: CommutePlan, journey: Journey, speed: WalkingSpeed,
                             minDelay: Int = 3, arriveBy: Date? = nil) -> [CommuteAlert] {
        var alerts: [CommuteAlert] = []
        let rides = journey.transitLegs
        if let cancelled = rides.first(where: \.cancelled) {
            alerts.append(CommuteAlert(
                kind: .cancelled,
                title: "\(plan.name): \(cancelled.line?.name ?? "A ride") is cancelled",
                body: "Your \(Self.time(journey.plannedDeparture)) connection to \(plan.to.name) doesn't run. Open Flink for the next one."
            ))
        }
        let delays = rides.compactMap { ride -> (Leg, Int)? in
            let delay = max(ride.departureDelay ?? 0, ride.arrivalDelay ?? 0) / 60
            return delay >= minDelay ? (ride, delay) : nil
        }
        if let worst = delays.max(by: { $0.1 < $1.1 }), !rides.contains(where: \.cancelled) {
            alerts.append(CommuteAlert(
                kind: .delayed,
                title: "\(plan.name): \(worst.0.line?.name ?? "Ride") +\(worst.1) min",
                body: "Your \(Self.time(journey.plannedDeparture)) connection arrives at \(Self.time(journey.arrival)).",
                minutes: worst.1
            ))
        }
        if let warning = journey.disruptions.first {
            alerts.append(CommuteAlert(
                kind: .disruption,
                title: "\(plan.name): \(warning.headline)",
                body: warning.details ?? "Check your connection in Flink."
            ))
        }
        if let missed = MissedChange.all(in: journey).first {
            alerts.append(CommuteAlert(kind: .tightChange, title: "\(plan.name): \(missed.title.lowercasedFirst)",
                                       body: missed.message + " Open Flink for another connection.", tag: "missed"))
        } else if let tight = ChangeCheck.tightChanges(in: journey, speed: speed, buffer: plan.preferences.transferBuffer).first {
            alerts.append(CommuteAlert(
                kind: .tightChange,
                title: "\(plan.name): tight change at \(tight.station)",
                body: "You have \(Int(tight.available / 60)) min; you need about \(Int((tight.needed / 60).rounded(.up))) min."
            ))
        }
        // A delay alert already names the arrival; a timetable that has nothing early enough doesn't.
        if let arriveBy, let arrives = journey.arrival, arrives.timeIntervalSince(arriveBy) >= 60,
           !alerts.contains(where: { $0.kind == .cancelled || $0.kind == .delayed }) {
            alerts.append(CommuteAlert(
                kind: .late,
                title: "\(plan.name): you'll arrive after \(Self.time(arriveBy))",
                body: "The best connection found arrives at \(Self.time(arrives))."
            ))
        }
        return alerts
    }

    private static func time(_ date: Date?) -> String {
        guard let date else { return "–" }
        return TimeOfDay(date).label
    }
}

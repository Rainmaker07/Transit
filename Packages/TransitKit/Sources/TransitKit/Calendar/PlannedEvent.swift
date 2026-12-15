import Foundation

/// A label for a planned event, e.g. Work or Friends.
public struct EventLabel: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Colour as 0xRRGGBB.
    public var colour: Int
    public var symbol: String
    public var isShift: Bool

    public init(id: String, name: String, colour: Int, symbol: String, isShift: Bool = false) {
        self.id = id
        self.name = name
        self.colour = colour
        self.symbol = symbol
        self.isShift = isShift
    }

    public static let work = EventLabel(id: "work", name: "Work", colour: 0x2F7DF6, symbol: "briefcase.fill", isShift: true)
    public static let travel = EventLabel(id: "travel", name: "Travel", colour: 0x1FB5A8, symbol: "airplane")
    public static let friends = EventLabel(id: "friends", name: "Friends", colour: 0xF5A623, symbol: "person.2.fill")
    public static let family = EventLabel(id: "family", name: "Family", colour: 0xE5568F, symbol: "house.fill")
    public static let appointment = EventLabel(id: "appointment", name: "Appointment", colour: 0x8E5CF5, symbol: "cross.case.fill")
    public static let other = EventLabel(id: "other", name: "Other", colour: 0x8A8F98, symbol: "calendar")

    public static let presets: [EventLabel] = [.work, .travel, .friends, .family, .appointment, .other]
}

/// A reusable shift, e.g. Early 06:00 to 14:00. `endsNextDay` for night shifts.
public struct ShiftTemplate: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var start: TimeOfDay
    public var end: TimeOfDay
    /// When you usually leave for this shift, e.g. 05:20 for an early shift at 06:00.
    public var leave: TimeOfDay?

    public init(id: UUID = UUID(), name: String, start: TimeOfDay, end: TimeOfDay, leave: TimeOfDay? = nil) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
        self.leave = leave
    }

    /// When you leave for the shift starting on `day`. A time later than the start in the day
    /// (a night shift starting at 00:30, leaving at 23:50) is the evening before.
    public func leaveDate(on day: Date, calendar: Calendar = .current) -> Date? {
        guard let leave else { return nil }
        let begins = start.on(day, calendar: calendar)
        var at = leave.on(day, calendar: calendar)
        if at > begins { at = calendar.date(byAdding: .day, value: -1, to: at) ?? at.addingTimeInterval(-86_400) }
        return at
    }

    public var endsNextDay: Bool { end <= start }

    public static let defaults: [ShiftTemplate] = [
        // Fixed ids, so every device has the same ones before any is changed.
        ShiftTemplate(id: UUID(uuidString: "5F1D2A10-0001-4000-8000-0000000000E1")!, name: "Early",
                      start: TimeOfDay(hour: 6, minute: 0), end: TimeOfDay(hour: 14, minute: 0)),
        ShiftTemplate(id: UUID(uuidString: "5F1D2A10-0001-4000-8000-0000000000E2")!, name: "Late",
                      start: TimeOfDay(hour: 14, minute: 0), end: TimeOfDay(hour: 22, minute: 0)),
        ShiftTemplate(id: UUID(uuidString: "5F1D2A10-0001-4000-8000-0000000000E3")!, name: "Night",
                      start: TimeOfDay(hour: 22, minute: 0), end: TimeOfDay(hour: 6, minute: 0)),
    ]

    /// The start and end on the given day.
    public func interval(on day: Date, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let s = start.on(day, calendar: calendar)
        var e = end.on(day, calendar: calendar)
        if e <= s { e = calendar.date(byAdding: .day, value: 1, to: e) ?? e.addingTimeInterval(86_400) }
        return (s, e)
    }
}

/// Something planned: a shift, a trip, a meeting with friends.
public struct PlannedEvent: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var labelID: String
    public var start: Date
    public var end: Date
    public var allDay: Bool
    public var place: Place?
    public var note: String
    /// When you usually leave to be there for the start.
    public var leaveAt: Date?

    public init(id: UUID = UUID(), title: String, labelID: String = EventLabel.other.id,
                start: Date, end: Date, allDay: Bool = false, place: Place? = nil, note: String = "",
                leaveAt: Date? = nil) {
        self.leaveAt = leaveAt
        self.id = id
        self.title = title
        self.labelID = labelID
        self.start = start
        self.end = max(end, start)
        self.allDay = allDay
        self.place = place
        self.note = note
    }

    /// Whether the event touches the day of `date` (an event over midnight shows on both days).
    public func occurs(on date: Date, calendar: Calendar = .current) -> Bool {
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return false }
        if start == end { return start >= dayStart && start < dayEnd }
        return start < dayEnd && end > dayStart
    }
}

public enum PlannedEvents {
    /// Events on a day, earliest first.
    public static func events(_ all: [PlannedEvent], on date: Date, calendar: Calendar = .current) -> [PlannedEvent] {
        all.filter { $0.occurs(on: date, calendar: calendar) }.sorted { $0.start < $1.start }
    }

    /// Events not over yet, earliest first.
    public static func upcoming(_ all: [PlannedEvent], after now: Date, limit: Int = 5) -> [PlannedEvent] {
        Array(all.filter { $0.end > now }.sorted { $0.start < $1.start }.prefix(limit))
    }

    /// One event per chosen day for a shift template.
    public static func shifts(template: ShiftTemplate, days: [Date], label: EventLabel = .work,
                              place: Place? = nil, calendar: Calendar = .current) -> [PlannedEvent] {
        days.map { day in
            let i = template.interval(on: day, calendar: calendar)
            return PlannedEvent(title: template.name, labelID: label.id, start: i.start, end: i.end, place: place,
                                leaveAt: template.leaveDate(on: day, calendar: calendar))
        }
    }

    /// Hours of events with the given label that start within the interval.
    public static func hours(_ all: [PlannedEvent], labelID: String, from: Date, to: Date) -> Double {
        all.filter { $0.labelID == labelID && $0.start >= from && $0.start < to && !$0.allDay }
            .reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 3600 }
    }
}

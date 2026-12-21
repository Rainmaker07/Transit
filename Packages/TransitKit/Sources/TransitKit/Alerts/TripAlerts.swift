import Foundation

/// A notification about a trip the user is on: when to leave, when to get off, and changes.
public struct TripAlert: Hashable, Identifiable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case leave, getOff, late, cancelled, lastTrain
    }

    /// Stable within one trip, so a refreshed timetable replaces the earlier notification.
    public var id: String
    public var kind: Kind
    public var fireDate: Date
    public var title: String
    public var body: String

    public init(id: String, kind: Kind, fireDate: Date, title: String, body: String) {
        self.id = id
        self.kind = kind
        self.fireDate = fireDate
        self.title = title
        self.body = body
    }
}

public enum TripAlerts {
    /// The notifications for a trip, from the live times where there are any.
    /// - Parameters:
    ///   - hints: where to board, by leg index ("Board at the front").
    ///   - exits: the exit to take at the end of a ride, by leg index.
    ///   - now: alerts before this are left out.
    public static func plan(for journey: Journey, speed: WalkingSpeed,
                            hints: [Int: String] = [:], exits: [Int: String] = [:],
                            now: Date = .now) -> [TripAlert] {
        let legs = journey.legs
        let rides = legs.indices.filter { legs[$0].isTransit }
        guard let first = rides.first else { return [] }
        var alerts: [TripAlert] = []

        // Leave: the first ride's departure less the walk to it at the user's pace.
        let ride = legs[first]
        if let departs = ride.departure ?? ride.plannedDeparture {
            let walk = walkTime(legs[..<first], speed: speed)
            let name = ride.line?.name ?? "train"
            var body = "\(name) to \(ride.direction ?? ride.destination.name) at \(TimeOfDay(departs).label) from \(ride.origin.name)"
            if let platform = ride.departurePlatform { body += ", platform \(platform)" }
            body += "."
            if let hint = hints[first] { body += " \(hint)." }
            if walk > 30 {
                alerts.append(TripAlert(id: "leave", kind: .leave, fireDate: departs.addingTimeInterval(-walk - 60),
                                        title: "Leave now for the \(name)",
                                        body: "About \(Int((walk / 60).rounded(.up))) min on foot. " + body))
            } else {
                alerts.append(TripAlert(id: "leave", kind: .leave, fireDate: departs.addingTimeInterval(-120),
                                        title: "\(name) leaves in 2 min", body: body))
            }
        }

        // Get off: as the train leaves the stop before the one to get off at.
        for (position, index) in rides.enumerated() {
            let ride = legs[index]
            guard let arrives = ride.arrival ?? ride.plannedArrival else { continue }
            var fire = arrives.addingTimeInterval(-90)
            if let stopovers = ride.stopovers, stopovers.count > 2 {
                let before = stopovers[stopovers.count - 2]
                if let leaves = before.departure ?? before.arrival ?? before.plannedDeparture { fire = leaves }
            }
            var body: String
            if position + 1 < rides.count {
                let next = legs[rides[position + 1]]
                body = "Change to the \(next.line?.name ?? "next ride") to \(next.direction ?? next.destination.name)"
                if let leaves = next.departure ?? next.plannedDeparture { body += " at \(TimeOfDay(leaves).label)" }
                if let platform = next.departurePlatform { body += ", platform \(platform)" }
                body += "."
                if let hint = hints[rides[position + 1]] { body += " \(hint)." }
            } else {
                body = "That's where you get off."
                if let last = legs.last, last.walking, let distance = last.distance, distance > 0 {
                    body += " Then about \(Int((speed.duration(forMeters: Double(distance)) / 60).rounded(.up))) min on foot to \(last.destination.name)."
                }
            }
            if let exit = exits[index] { body = "Take the exit to \(exit). " + body }
            alerts.append(TripAlert(id: "getOff-\(index)", kind: .getOff, fireDate: fire,
                                    title: "Next stop: \(ride.destination.name)", body: body))
        }
        return alerts.filter { $0.fireDate > now }
    }

    /// An alert to send now when the refreshed timetable changes the trip: a ride cancelled, or
    /// the arrival `threshold` minutes later (or earlier) than the user was last told.
    public static func change(from old: Journey, to new: Journey, threshold: Int = 3) -> TripAlert? {
        change(from: Told(old), to: new, threshold: threshold)
    }

    /// What the user last heard about a trip. A new time is compared with this, not with the last
    /// look-up, or a delay that grows a minute at a time would never be told.
    public struct Told: Codable, Hashable, Sendable {
        public var arrival: Date?
        public var cancelled: Set<String>

        public init(_ journey: Journey) {
            arrival = journey.arrival
            cancelled = Set(journey.transitLegs.filter(\.cancelled).map(\.id))
        }
    }

    public static func change(from old: Told, to new: Journey, threshold: Int = 3) -> TripAlert? {
        let wasCancelled = old.cancelled
        if let cancelled = new.transitLegs.first(where: { $0.cancelled && !wasCancelled.contains($0.id) }) {
            return TripAlert(id: "cancelled-\(cancelled.id)", kind: .cancelled, fireDate: .now,
                             title: "\(cancelled.line?.name ?? "A ride") is cancelled",
                             body: "Your connection to \(new.legs.last?.destination.name ?? "your stop") no longer works. Open Flink for another one.")
        }
        guard let before = old.arrival, let after = new.arrival else { return nil }
        let minutes = Int((after.timeIntervalSince(before) / 60).rounded())
        guard abs(minutes) >= threshold else { return nil }
        let late = new.transitLegs.max { ($0.arrivalDelay ?? 0) < ($1.arrivalDelay ?? 0) }
        let delay = (new.legs.last?.arrivalDelay ?? 0) / 60
        let title = minutes > 0
            ? "\(late?.line?.name ?? "Your trip") is running late"
            : "You'll arrive earlier"
        var body = "Now arriving at \(new.legs.last?.destination.name ?? "your stop") at \(TimeOfDay(after).label)"
        if delay != 0 { body += " (\(delay > 0 ? "+" : "")\(delay) min)" }
        return TripAlert(id: "late-\(TimeOfDay(after).label)", kind: .late, fireDate: .now, title: title, body: body + ".")
    }

    /// Time to walk the legs at `speed`: by distance where known, else the timetable's time.
    static func walkTime(_ legs: ArraySlice<Leg>, speed: WalkingSpeed) -> TimeInterval {
        legs.filter(\.walking).reduce(0) { total, leg in
            if let distance = leg.distance, distance > 0 { return total + speed.duration(forMeters: Double(distance)) }
            if let start = leg.departure, let end = leg.arrival { return total + end.timeIntervalSince(start) }
            return total
        }
    }
}

/// Where a trip stands at a moment: before leaving, on a ride, changing, or there.
public enum TripPhase: Hashable, Sendable {
    case before(leave: Date)
    case riding(legIndex: Int)
    case changing(nextLegIndex: Int)
    case arrived

    public static func of(_ journey: Journey, at now: Date = .now) -> TripPhase {
        let legs = journey.legs
        guard let arrival = journey.arrival, now < arrival else { return .arrived }
        if let departure = journey.departure, now < departure { return .before(leave: departure) }
        for (index, leg) in legs.enumerated() where leg.isTransit {
            let start = leg.departure ?? leg.plannedDeparture ?? .distantPast
            let end = leg.arrival ?? leg.plannedArrival ?? .distantFuture
            if now < start { return index == legs.firstIndex(where: \.isTransit) ? .before(leave: start) : .changing(nextLegIndex: index) }
            if now < end { return .riding(legIndex: index) }
        }
        return .arrived
    }
}

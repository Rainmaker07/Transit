import Foundation

/// A notification about a trip the user is on: when to leave, when to get off, and changes.
public struct TripAlert: Hashable, Identifiable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case leave, getOff, late, cancelled, missed, lastTrain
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
        // Nobody gets on a cancelled or missed ride, and what comes after it is another trip.
        let missed = Set(MissedChange.all(in: journey).map(\.nextLegIndex))
        let running = Array(rides.prefix { !legs[$0].cancelled && !missed.contains($0) })
        guard !running.isEmpty else { return [] }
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
        for (position, index) in running.enumerated() {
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
                let name = next.line?.name ?? "next ride"
                if next.cancelled {
                    body = "The \(name) from here is cancelled. Open Flink for another connection."
                } else if let leaves = next.departure ?? next.plannedDeparture, leaves < arrives {
                    body = "The \(name) at \(TimeOfDay(leaves).label) leaves before you get there. Open Flink for another connection."
                } else {
                    body = "Change to the \(name) to \(next.direction ?? next.destination.name)"
                    if let leaves = next.departure ?? next.plannedDeparture { body += " at \(TimeOfDay(leaves).label)" }
                    if let platform = next.departurePlatform { body += ", platform \(platform)" }
                    body += "."
                    if let hint = hints[rides[position + 1]] { body += " \(hint)." }
                }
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
        /// Changes known not to work any more, by the ride that is missed. Optional: older saved trips lack it.
        public var missed: Set<String>?

        public init(_ journey: Journey) {
            arrival = journey.arrival
            cancelled = Set(journey.transitLegs.filter(\.cancelled).map(\.id))
            missed = Set(MissedChange.all(in: journey).map(\.next.id))
        }

        /// What is all right again is no longer known as a problem, so it is told when it comes back.
        public mutating func settle(with journey: Journey) {
            let now = Told(journey)
            cancelled.formIntersection(now.cancelled)
            missed = (missed ?? []).intersection(now.missed ?? [])
        }
    }

    public static func change(from old: Told, to new: Journey, threshold: Int = 3, now: Date = .now) -> TripAlert? {
        let wasCancelled = old.cancelled
        if let cancelled = new.transitLegs.first(where: { $0.cancelled && !wasCancelled.contains($0.id) }) {
            return TripAlert(id: "cancelled-\(cancelled.id)", kind: .cancelled, fireDate: .now,
                             title: "\(cancelled.line?.name ?? "A ride") is cancelled",
                             body: "Your connection to \(new.legs.last?.destination.name ?? "your stop") no longer works. Open Flink for another one.")
        }
        if let missed = MissedChange.all(in: new).first(where: { !(old.missed ?? []).contains($0.next.id) && $0.arrives > now }) {
            return TripAlert(id: "missed-\(missed.next.id)", kind: .missed, fireDate: .now, title: missed.title,
                             body: missed.message + " Open Flink for another connection.")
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

/// A change that no longer works: by the live times, the next ride leaves before the one before it arrives.
public struct MissedChange: Hashable, Sendable {
    /// Index of the ride that is missed.
    public var nextLegIndex: Int
    public var arriving: Leg
    public var next: Leg
    public var arrives: Date
    public var leaves: Date

    /// "You will miss the U8".
    public var title: String { "You will miss the \(next.line?.name ?? "next ride")" }

    /// "The U7 reaches U Hermannplatz at 16:49, and the U8 leaves at 16:47."
    public var message: String {
        "The \(arriving.line?.name ?? "ride before") reaches \(arriving.destination.name) at \(TimeOfDay(arrives).label), "
            + "and the \(next.line?.name ?? "next ride") leaves at \(TimeOfDay(leaves).label)."
    }

    /// The changes of a journey that don't work, up to the first cancelled ride.
    public static func all(in journey: Journey) -> [MissedChange] {
        // One Flink put together knowing that the change is short says so already.
        guard journey.transferRisk == nil else { return [] }
        var result: [MissedChange] = []
        var before: Leg?
        for (index, leg) in journey.legs.enumerated() where leg.isTransit {
            if leg.cancelled { break }
            if let before, let arrives = before.arrival ?? before.plannedArrival, let leaves = leg.departure ?? leg.plannedDeparture,
               leaves < arrives {
                result.append(MissedChange(nextLegIndex: index, arriving: before, next: leg, arrives: arrives, leaves: leaves))
            }
            before = leg
        }
        return result
    }
}

/// A trip that no longer works: a ride is cancelled, or a change will be missed. What is needed to look for
/// another way from where you will be then.
public struct TripBreak: Hashable, Sendable {
    /// The index of the ride that can't be taken.
    public var legIndex: Int
    public var rideId: String
    public var title: String
    public var message: String
    /// Where the other way starts: where the ride before ends, or where the trip starts.
    public var from: Place
    /// The line arriving there, when there is a ride before.
    public var arrivingLine: String?
    /// When you are there.
    public var time: Date
    public var to: Place
    /// Stops on the way still to come.
    public var stops: [TripStop]

    public static func of(_ journey: Journey, now: Date = .now) -> TripBreak? {
        let legs = journey.legs
        guard let to = legs.last?.destination, (journey.arrival ?? .distantFuture) > now else { return nil }
        let rides = legs.indices.filter { legs[$0].isTransit }
        let missed = MissedChange.all(in: journey).first
        let cancelled = rides.first { legs[$0].cancelled }
        guard let index = [missed?.nextLegIndex, cancelled].compactMap({ $0 }).min() else { return nil }
        let ride = legs[index]
        let leaves = ride.departure ?? ride.plannedDeparture
        // Long gone: whoever was there has found another way.
        if let leaves, leaves < now.addingTimeInterval(-15 * 60) { return nil }
        let before = rides.last { $0 < index }.map { legs[$0] }
        var time = max(now, before.flatMap { $0.arrival ?? $0.plannedArrival } ?? now)
        let ahead = journey.stays.filter { $0.legIndex > (rides.last { $0 < index } ?? -1) }
        // A stay just before the ride still happens first.
        time += Double(ahead.filter { $0.legIndex <= index }.reduce(0) { $0 + $1.minutes } * 60)
        let title: String
        var message: String
        if let missed, missed.nextLegIndex == index {
            title = missed.title
            message = missed.message
            if let delay = missed.arriving.arrivalDelay, delay >= 60 {
                // Named once: "Your U7 is 6 min late. It reaches …"
                message = "Your \(missed.arriving.line?.name ?? "ride") is \(delay / 60) min late. It reaches "
                    + "\(missed.arriving.destination.name) at \(TimeOfDay(missed.arrives).label), and the "
                    + "\(missed.next.line?.name ?? "next ride") leaves at \(TimeOfDay(missed.leaves).label)."
            }
        } else {
            title = "The \(ride.line?.name ?? "ride") is cancelled"
            message = "The \(ride.line?.name ?? "ride") to \(ride.direction ?? ride.destination.name)"
            if let leaves { message += " at \(TimeOfDay(leaves).label)" }
            message += " from \(ride.origin.name) is not running."
        }
        return TripBreak(legIndex: index, rideId: ride.id, title: title, message: message,
                         from: before?.destination ?? legs[0].origin, arrivingLine: before?.line?.name, time: time, to: to,
                         stops: ahead.filter { $0.legIndex > index }.map { TripStop(place: $0.place, minutes: $0.minutes) })
    }

    /// Whether `journey` is a way on: it runs, its changes work, and it doesn't use the ride that failed.
    public func offers(_ journey: Journey) -> Bool {
        (journey.departure ?? .distantPast) >= time.addingTimeInterval(-60)
            && !journey.legs.contains { $0.cancelled || ($0.isTransit && $0.id == rideId) }
            && MissedChange.all(in: journey).isEmpty
    }

    /// The trip as it was ridden up to here, then `next`: what goes into the history.
    public func ridden(_ old: Journey, then next: Journey) -> Journey {
        var done = Array(old.legs.prefix(legIndex))
        // The walk to the ride that isn't taken.
        while done.last?.walking == true { done.removeLast() }
        guard !done.isEmpty else { return next }
        var joined = next
        joined.legs = done + next.legs
        joined.stays = next.stays.map { stay in
            var stay = stay
            stay.legIndex += done.count
            return stay
        }
        return joined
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

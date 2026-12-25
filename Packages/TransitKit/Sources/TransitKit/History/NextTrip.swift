import Foundation

/// A place the user is likely to head for now, from the trips they took before.
public struct SuggestedTrip: Equatable, Sendable {
    public var destination: Place
    /// How well past trips fit now: about 1 is one trip from here at this hour on this day.
    public var score: Double
    /// Different days with a past trip that fits.
    public var matches: Int
}

/// Picks the trip for the big tile on Today from the trips the user ticked as taken: the ones that
/// started near where they are now, at about this time of day, on a like day, and that they took
/// often and lately.
public enum NextTripSuggester {
    /// Below this the history says too little and the caller falls back to Home and Work.
    public static let minimumScore = 0.9
    /// Taken on this many different days before it is suggested: once, or twice by chance, is no habit.
    public static let minimumDays = 3
    /// How far from the old start still counts as "from here" (the weight falls off smoothly).
    static let hereScale = 700.0
    /// Minutes either side of now at which a past trip still counts.
    static let hourScale = 50.0
    /// Days after which a trip counts half as much.
    static let halfLifeDays = 90.0

    public static func best(from trips: [TakenTrip], here: Coordinate?, now: Date = .now,
                            calendar: Calendar = .current) -> SuggestedTrip? {
        struct Group { var place: Place; var point: Coordinate?; var last: Date; var score = 0.0; var days: Set<Date> = [] }
        var groups: [String: Group] = [:]
        for trip in trips {
            guard let end = destination(of: trip) else { continue }
            let weight = weight(of: trip, here: here, now: now, calendar: calendar)
            guard weight > 0.02 else { continue }
            let key = end.place.id.isEmpty ? StationName.key(end.place.name) : end.place.id
            var group = groups[key] ?? Group(place: end.place, point: end.point, last: trip.departure)
            group.score += weight
            if weight >= 0.25 { group.days.insert(calendar.startOfDay(for: trip.departure)) }
            // The latest name and place win, whatever order the trips come in.
            if trip.departure >= group.last {
                group.place = end.place
                group.point = end.point ?? group.point
                group.last = trip.departure
            }
            groups[key] = group
        }
        let candidates = groups.values.filter { group in
            // Not where the user already is.
            guard let here, let point = group.point else { return true }
            return here.distance(to: point) > 250
        }
        guard let top = candidates.filter({ $0.score >= minimumScore && $0.days.count >= minimumDays })
            .max(by: { $0.score < $1.score }) else { return nil }
        return SuggestedTrip(destination: top.place, score: top.score, matches: top.days.count)
    }

    /// How much one past trip counts: 0 to 1 for how near its start is to here, how close its
    /// time of day is to now, how alike the day is, times a slow fade with age.
    static func weight(of trip: TakenTrip, here: Coordinate?, now: Date, calendar: Calendar) -> Double {
        var place = 0.5
        if let here, let start = startPoint(of: trip) {
            let d = here.distance(to: start) / hereScale
            place = exp(-d * d)
        }
        let delta = minuteDistance(minuteOfDay(trip.departure, calendar), minuteOfDay(now, calendar))
        let hour = exp(-pow(Double(delta) / hourScale, 2))
        let weekend: Set<Int> = [1, 7]
        let tripDay = calendar.component(.weekday, from: trip.departure)
        let today = calendar.component(.weekday, from: now)
        let day = tripDay == today ? 1.0 : weekend.contains(tripDay) == weekend.contains(today) ? 0.7 : 0.3
        let age = max(0, now.timeIntervalSince(trip.departure)) / 86_400
        let recency = pow(0.5, age / halfLifeDays)
        return place * hour * day * recency
    }

    /// Where the trip began on the map: the user's position when it was recorded, else where the
    /// first ride boarded.
    static func startPoint(of trip: TakenTrip) -> Coordinate? {
        if let first = trip.legs.first, let point = first.originPoint { return point }
        return trip.rides.first?.route?.first
    }

    /// Where the trip ended, as a place the planner can start a search to.
    static func destination(of trip: TakenTrip) -> (place: Place, point: Coordinate?)? {
        guard let last = trip.legs.last, !last.destination.isEmpty,
              last.destination != TakenLeg.currentLocationName else { return nil }
        let point = last.destinationPoint ?? last.route?.last
        if let id = last.destinationId {
            return (Place(kind: .stop, id: id, name: last.destination, coordinate: point), point)
        }
        guard let point else { return nil }
        return (Place(kind: .location, id: "", name: last.destination, address: last.destination, coordinate: point), point)
    }

    static func minuteOfDay(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// Around midnight too: 23:50 and 00:10 are 20 minutes apart.
    static func minuteDistance(_ a: Int, _ b: Int) -> Int {
        let d = abs(a - b)
        return min(d, 24 * 60 - d)
    }
}

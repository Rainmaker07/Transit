@preconcurrency import ActivityKit
import SwiftUI
import TransitKit

/// The Live Activity of a trip the user is on. Shared by the app, which starts and updates it,
/// and the widget extension, which draws it on the lock screen and in the Dynamic Island.
struct TripActivityAttributes: ActivityAttributes {
    struct Ride: Codable, Hashable {
        var line: String
        var product: String?
        var direction: String
        var from: String
        var to: String
        var departure: Date
        var arrival: Date
        var platform: String?
        /// "Board at the front".
        var hint: String?
        /// The exit to take at `to`.
        var exit: String?
        var cancelled = false

        var lineValue: Line { Line(name: line, product: product.flatMap(Product.init(rawValue:))) }
    }

    struct ContentState: Codable, Hashable {
        var rides: [Ride]
        /// When to leave the start, at the user's walking pace.
        var leaveAt: Date
        var arrival: Date
        /// Minutes late at the destination; negative for early.
        var delayMinutes: Int
        var updated: Date

        /// The ride to show at `date`: the one under way, else the next.
        func currentRide(at date: Date) -> Ride? {
            rides.first { $0.arrival > date } ?? rides.last
        }

        /// The next moment the lock screen should look different: leaving, a ride departing or arriving.
        func nextChange(after date: Date) -> Date? {
            ([leaveAt] + rides.flatMap { [$0.departure, $0.arrival] }).filter { $0 > date }.min()
        }

        func ride(after ride: Ride) -> Ride? {
            guard let index = rides.firstIndex(of: ride), index + 1 < rides.count else { return nil }
            return rides[index + 1]
        }
    }

    var destination: String
    /// A countdown to leaving for the next commute trip, rather than a trip under way.
    var leaveNow: Bool = false
    /// The push server's id for the journey this activity follows, so it can update it by push.
    var watchId: String?
}

/// Dates travel as seconds since 1970, so a push from the server (which can't know Apple's
/// reference date) decodes the same as an update made by the app.
private enum Seconds {
    static func decode<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) throws -> Date {
        Date(timeIntervalSince1970: try container.decode(Double.self, forKey: key))
    }

    static func encode<K: CodingKey>(_ date: Date, _ container: inout KeyedEncodingContainer<K>, _ key: K) throws {
        try container.encode(date.timeIntervalSince1970, forKey: key)
    }
}

extension TripActivityAttributes.Ride {
    private enum CodingKeys: String, CodingKey {
        case line, product, direction, from, to, departure, arrival, platform, hint, exit, cancelled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        line = try c.decode(String.self, forKey: .line)
        product = try c.decodeIfPresent(String.self, forKey: .product)
        direction = try c.decode(String.self, forKey: .direction)
        from = try c.decode(String.self, forKey: .from)
        to = try c.decode(String.self, forKey: .to)
        departure = try Seconds.decode(c, .departure)
        arrival = try Seconds.decode(c, .arrival)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        hint = try c.decodeIfPresent(String.self, forKey: .hint)
        exit = try c.decodeIfPresent(String.self, forKey: .exit)
        cancelled = try c.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(line, forKey: .line)
        try c.encodeIfPresent(product, forKey: .product)
        try c.encode(direction, forKey: .direction)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try Seconds.encode(departure, &c, .departure)
        try Seconds.encode(arrival, &c, .arrival)
        try c.encodeIfPresent(platform, forKey: .platform)
        try c.encodeIfPresent(hint, forKey: .hint)
        try c.encodeIfPresent(exit, forKey: .exit)
        try c.encode(cancelled, forKey: .cancelled)
    }
}

extension TripActivityAttributes.ContentState {
    private enum CodingKeys: String, CodingKey { case rides, leaveAt, arrival, delayMinutes, updated }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rides = try c.decode([TripActivityAttributes.Ride].self, forKey: .rides)
        leaveAt = try Seconds.decode(c, .leaveAt)
        arrival = try Seconds.decode(c, .arrival)
        delayMinutes = try c.decodeIfPresent(Int.self, forKey: .delayMinutes) ?? 0
        updated = try Seconds.decode(c, .updated)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rides, forKey: .rides)
        try Seconds.encode(leaveAt, &c, .leaveAt)
        try Seconds.encode(arrival, &c, .arrival)
        try c.encode(delayMinutes, forKey: .delayMinutes)
        try Seconds.encode(updated, &c, .updated)
    }
}

extension TripActivityAttributes.ContentState {
    init(journey: Journey, speed: WalkingSpeed, hints: [Int: String], exits: [Int: String], now: Date = .now) {
        let legs = journey.legs
        rides = legs.indices.filter { legs[$0].isTransit }.compactMap { index in
            let leg = legs[index]
            guard let departure = leg.departure ?? leg.plannedDeparture,
                  let arrival = leg.arrival ?? leg.plannedArrival else { return nil }
            return TripActivityAttributes.Ride(
                line: leg.line?.name ?? "?", product: leg.line?.product?.rawValue,
                direction: leg.direction ?? leg.destination.name,
                from: leg.origin.name, to: leg.destination.name,
                departure: departure, arrival: arrival, platform: leg.departurePlatform,
                hint: hints[index], exit: exits[index], cancelled: leg.cancelled
            )
        }
        let firstRide = legs.firstIndex(where: \.isTransit) ?? 0
        let walk = legs[..<firstRide].filter(\.walking).reduce(0.0) { total, leg in
            total + (leg.distance.map { speed.duration(forMeters: Double($0)) } ?? 0)
        }
        leaveAt = (rides.first?.departure ?? journey.departure ?? now).addingTimeInterval(-walk)
        arrival = journey.arrival ?? rides.last?.arrival ?? now
        delayMinutes = (legs.last?.arrivalDelay ?? 0) / 60
        updated = now
    }
}

/// The lock screen view of the trip: where you are in it, where to get off, and when you arrive.
struct TripLockScreenView: View {
    let destination: String
    let state: TripActivityAttributes.ContentState
    var now: Date = .now
    /// The system marks an activity stale once its stale date passes; that is when it is drawn again,
    /// so a countdown that has run out can give way to what comes next.
    var isStale = false

    var body: some View {
        let ride = state.currentRide(at: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label("To \(ShortName.destination(destination))", systemImage: "tram.fill")
                    .font(.footnote.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text("arrive \(state.arrival.formatted(date: .omitted, time: .shortened))")
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                if state.delayMinutes != 0 {
                    Text(state.delayMinutes > 0 ? "+\(state.delayMinutes)" : "\(state.delayMinutes)")
                        .font(.caption.bold())
                        .foregroundStyle(state.delayMinutes > 0 ? .red : .green)
                }
            }
            // Only while there is still time to leave: once it has passed the countdown would sit at 0:00.
            if state.leaveAt > now, !isStale {
                HStack(alignment: .firstTextBaseline) {
                    Label("Leave in", systemImage: "figure.walk.departure")
                        .font(.subheadline.weight(.semibold))
                    Text(timerInterval: now...state.leaveAt, countsDown: true)
                        .font(.title3.weight(.heavy))
                        .monospacedDigit()
                    Spacer()
                    Text("by \(state.leaveAt.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let ride {
                HStack(spacing: 10) {
                    LineBadge(line: ride.lineValue)
                    VStack(alignment: .leading, spacing: 1) {
                        if ride.cancelled {
                            Text("Cancelled – open Flink").font(.headline).foregroundStyle(.red)
                        } else if ride.departure > now {
                            // The time goes on the line below, so the stop's name has the whole of this one.
                            Text(ShortName.withoutCity(ride.from))
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text([ride.departure.formatted(date: .omitted, time: .shortened), ride.platform.map { "Pl. \($0)" }, ride.hint ?? "to \(ShortName.withoutCity(ride.direction))"].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Get off at \(ShortName.withoutCity(ride.to))").font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                            Text(ride.exit.map { "Exit: \($0)" } ?? "at \(ride.arrival.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(timerInterval: now...max(now, ride.departure > now ? ride.departure : ride.arrival), countsDown: true)
                        .font(.title3.weight(.heavy))
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        .minimumScaleFactor(0.6)
                }
                if let next = state.ride(after: ride) {
                    HStack(spacing: 6) {
                        Text("then").foregroundStyle(.secondary)
                        LineBadge(line: next.lineValue, compact: true)
                        Text("at \(next.departure.formatted(date: .omitted, time: .shortened)) to \(ShortName.withoutCity(next.direction))")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(12)
    }
}

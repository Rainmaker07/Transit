import Foundation

/// A stop on the way where the user gets out for a while: "Pharmacy, 10 minutes".
public struct TripStop: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var place: Place
    /// How long they stay.
    public var minutes: Int

    public init(id: UUID = UUID(), place: Place, minutes: Int = 10) {
        self.id = id
        self.place = place
        self.minutes = minutes
    }

    public static let most = 3
    public static let choices = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180]
}

/// Where a journey with several stops pauses.
public struct Stay: Codable, Hashable, Sendable {
    /// The index of the leg that goes on from here.
    public var legIndex: Int
    public var place: Place
    /// The minutes asked for; the timetable may give more.
    public var minutes: Int
}

/// Trips with stops on the way. The timetable only knows journeys from A to B, so each part is searched by
/// itself and the parts are joined to one journey, which can be opened, followed and refreshed like any other.
public enum StopTrips {
    typealias Search = @Sendable (_ from: Place, _ to: Place, _ time: BVGClient.TimeReference?) async throws -> [Journey]

    /// One journey made of `parts`, staying `stops` in between.
    static func join(_ parts: [Journey], stops: [TripStop]) -> Journey {
        var joined = Journey(legs: [])
        for (index, part) in parts.enumerated() {
            if index > 0, stops.indices.contains(index - 1) {
                let stop = stops[index - 1]
                joined.stays.append(Stay(legIndex: joined.legs.count, place: stop.place, minutes: stop.minutes))
            }
            joined.legs += part.legs
        }
        joined.refreshToken = Token(parts: parts, stops: stops)?.text
        return joined
    }

    /// Up to five trips through all of `stops`, soonest first.
    static func find(from: Place, to: Place, stops: [TripStop], time: BVGClient.TimeReference?,
                     maxTransfers: Int? = nil, search: Search) async throws -> [Journey] {
        // The most changes asked for count for the whole trip, not for each part by itself.
        func fits(_ journeys: [Journey], with chain: [Journey] = []) -> [Journey] {
            guard let maxTransfers else { return journeys }
            let used = chain.reduce(0) { $0 + $1.transfers }
            return journeys.filter { used + $0.transfers <= maxTransfers }
        }
        let places = [from] + stops.map(\.place) + [to]
        var chains: [[Journey]]
        if case let .arrival(end) = time {
            // From the end: the last part arrives in time, the one before it in time for that one.
            chains = fits(try await search(places[places.count - 2], to, .arrival(end))).filter(runs).map { [$0] }
            for index in stops.indices.reversed() {
                let stay = Double(stops[index].minutes * 60)
                func deadline(_ chain: [Journey]) -> Date? { chain.first?.departure?.addingTimeInterval(-stay) }
                guard let latest = chains.compactMap(deadline).max() else { return [] }
                var pool = try await search(places[index], places[index + 1], .arrival(latest)).filter(runs)
                var next: [[Journey]] = []
                for chain in chains {
                    guard let limit = deadline(chain) else { continue }
                    if best(before: limit, in: fits(pool, with: chain)) == nil {
                        pool += ((try? await search(places[index], places[index + 1], .arrival(limit))) ?? []).filter(runs)
                    }
                    if let part = best(before: limit, in: fits(pool, with: chain)) { next.append([part] + chain) }
                }
                chains = next
            }
        } else {
            chains = fits(try await search(from, places[1], time)).filter(runs).map { [$0] }
            for index in stops.indices {
                let stay = Double(stops[index].minutes * 60)
                func readyTime(_ chain: [Journey]) -> Date? { chain.last?.arrival?.addingTimeInterval(stay) }
                guard let earliest = chains.compactMap(readyTime).min() else { return [] }
                var pool = try await search(places[index + 1], places[index + 2], .departure(earliest)).filter(runs)
                var next: [[Journey]] = []
                for chain in chains {
                    guard let ready = readyTime(chain) else { continue }
                    if best(after: ready, in: fits(pool, with: chain)) == nil {
                        pool += ((try? await search(places[index + 1], places[index + 2], .departure(ready))) ?? []).filter(runs)
                    }
                    if let part = best(after: ready, in: fits(pool, with: chain)) { next.append(chain + [part]) }
                }
                chains = next
            }
        }
        // Leaving earlier only to wait longer on the way is no choice of its own.
        var result: [Journey] = []
        for journey in chains.map({ join($0, stops: stops) }).sorted(by: { ($0.departure ?? .distantPast) > ($1.departure ?? .distantPast) }) {
            guard let arrives = journey.arrival else { continue }
            if !result.contains(where: { ($0.arrival ?? .distantFuture) <= arrives }) { result.append(journey) }
        }
        return Array(result.reversed().prefix(5))
    }

    private static func runs(_ journey: Journey) -> Bool {
        !journey.legs.isEmpty && !journey.legs.contains(where: \.cancelled) && MissedChange.all(in: journey).isEmpty
    }

    /// The one arriving first of those leaving from `ready` on. A walk can start at any time.
    private static func best(after ready: Date, in pool: [Journey]) -> Journey? {
        pool.compactMap { journey -> Journey? in
            guard let leaves = journey.departure else { return nil }
            if journey.transitLegs.isEmpty { return journey.shifted(by: ready.timeIntervalSince(leaves)) }
            return leaves >= ready ? journey : nil
        }.min { ($0.arrival ?? .distantFuture, $1.departure ?? .distantPast) < ($1.arrival ?? .distantFuture, $0.departure ?? .distantPast) }
    }

    /// The one leaving last of those arriving by `limit`.
    private static func best(before limit: Date, in pool: [Journey]) -> Journey? {
        pool.compactMap { journey -> Journey? in
            guard let arrives = journey.arrival else { return nil }
            if journey.transitLegs.isEmpty { return journey.shifted(by: limit.timeIntervalSince(arrives)) }
            return arrives <= limit ? journey : nil
        }.max { ($0.departure ?? .distantPast) < ($1.departure ?? .distantPast) }
    }

    /// The refresh tokens of the parts in one text, which stands for the whole trip in the history, on the
    /// watch and on the push server.
    struct Token: Codable, Hashable, Sendable {
        struct Part: Codable, Hashable, Sendable {
            var token: String
            var walks: AddedWalks?
        }

        static let prefix = "flink-stops:"
        var parts: [Part]
        var stops: [TripStop]

        init?(parts: [Journey], stops: [TripStop]) {
            var known: [Part] = []
            for part in parts {
                guard let token = part.refreshToken else { return nil }
                known.append(Part(token: token, walks: part.addedWalks))
            }
            self.parts = known
            self.stops = stops.map { stop in
                var stop = stop
                stop.place.lines = nil
                return stop
            }
        }

        init?(_ text: String) {
            guard text.hasPrefix(Self.prefix), let data = Data(base64Encoded: String(text.dropFirst(Self.prefix.count))),
                  let decoded = try? JSONDecoder().decode(Token.self, from: data) else { return nil }
            self = decoded
        }

        var text: String? {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return (try? encoder.encode(self)).map { Self.prefix + $0.base64EncodedString() }
        }
    }

    /// Whether a refresh token stands for a trip with stops, which not every push server can follow.
    public static func isToken(_ text: String) -> Bool { text.hasPrefix(Token.prefix) }
}

extension Journey {
    /// The same journey at another time; for walks, which leave whenever you like.
    func shifted(by seconds: TimeInterval) -> Journey {
        var journey = self
        for index in journey.legs.indices {
            journey.legs[index].departure?.addTimeInterval(seconds)
            journey.legs[index].plannedDeparture?.addTimeInterval(seconds)
            journey.legs[index].arrival?.addTimeInterval(seconds)
            journey.legs[index].plannedArrival?.addTimeInterval(seconds)
        }
        return journey
    }
}

extension BVGClient {
    /// Trips from `origin` to `destination` with `stops` on the way.
    public func journeys(from origin: Place, to destination: Place, stops: [TripStop], time: TimeReference? = nil,
                         settings: SearchSettings) async throws -> [Journey] {
        // The stops take the place of "via"; lines that must be used count for the whole trip.
        var preferences = settings.preferences
        preferences.via = nil
        preferences.requiredLines = nil
        let settings = settings.with(preferences)
        return try await StopTrips.find(from: origin, to: destination, stops: stops, time: time,
                                        maxTransfers: preferences.maxTransfers) { from, to, time in
            try await self.journeys(from: from, to: to, time: time, results: 6, settings: settings, remarks: true).journeys
        }
    }

    /// The rides of each part of `known`, to find them again by; nil for each when it doesn't fit the token.
    static func parts(of known: Journey?, in trip: StopTrips.Token) -> [Journey?] {
        let none = [Journey?](repeating: nil, count: trip.parts.count)
        guard let known, known.stays.count == trip.parts.count - 1 else { return none }
        let cuts = [0] + known.stays.map(\.legIndex) + [known.legs.count]
        guard zip(cuts, cuts.dropFirst()).allSatisfy({ $0 < $1 }) else { return none }
        return zip(trip.parts, zip(cuts, cuts.dropFirst())).map { part, cut in
            Journey(legs: Array(known.legs[cut.0..<cut.1]), refreshToken: part.token)
        }
    }

    /// Looks every part of a trip with stops up again.
    func refresh(_ trip: StopTrips.Token, remarks: Bool, known: Journey? = nil) async throws -> Journey {
        let rides = Self.parts(of: known, in: trip)
        let parts = try await withThrowingTaskGroup(of: (Int, Journey).self) { group in
            for (index, part) in trip.parts.enumerated() {
                let before = rides[index]
                group.addTask {
                    (index, try await self.refreshJourney(token: part.token, keeping: part.walks, remarks: remarks, known: before))
                }
            }
            var found: [Int: Journey] = [:]
            for try await (index, journey) in group { found[index] = journey }
            return found.sorted { $0.key < $1.key }.map(\.value)
        }
        return StopTrips.join(parts, stops: trip.stops)
    }
}

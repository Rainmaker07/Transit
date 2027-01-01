import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum BVGError: LocalizedError, Sendable {
    case badURL
    case http(status: Int, message: String?)
    case decoding(String)
    case noStopNear(String, metres: Int)
    case sameStartAndDestination

    /// HAFAS H9220: no stop within walking distance of an address.
    public var isNoStopNearAddress: Bool {
        if case let .http(_, message) = self { return message?.contains("H9220") ?? false }
        return false
    }

    /// The service doesn't know a stop id it was given. A stop kept from an earlier search can carry an id
    /// the server asked now doesn't have, though the stop itself is still there.
    public var isUnknownStop: Bool {
        guard case let .http(_, message) = self, let message else { return false }
        return message.contains("location/stop not found") || message.contains("H9260")
    }

    /// Plain words for the timetable service's error codes, e.g. "H890: journeys search unsuccessful".
    static func explain(_ message: String) -> String? {
        let codes: [(String, String)] = [
            ("H9220", "There's no stop within walking distance of this address. Pick a stop nearby instead."),
            ("H890", "No connection found for this time. Try a later time or other options."),
            ("H9240", "No connection found. Try other options, like more changes or other modes."),
            ("H9230", "The timetable service couldn't plan this trip right now. Try again in a moment."),
            ("H9250", "The timetable service couldn't plan this trip right now. Try again in a moment."),
            ("H9260", "The start or destination isn't known to the timetable. Pick it again from the search."),
            ("H895", "Start and destination are too close together for a connection."),
            ("H899", "There's no timetable data for this date."),
            ("location/stop not found", "The timetable doesn't know one of these stops. Pick it again from the search."),
        ]
        return codes.first { message.contains($0.0) }?.1
    }

    public var errorDescription: String? {
        switch self {
        case .badURL: return "Invalid request."
        case let .noStopNear(name, metres):
            let limit = metres >= 1000 ? String(format: metres % 1000 == 0 ? "%.0f km" : "%.1f km", Double(metres) / 1000) : "\(metres) m"
            return "There's no stop within \(limit) of \(name). Pick a stop instead, or allow a longer walk in Settings › Walking."
        case .sameStartAndDestination:
            return "Start and destination are the same place. Pick a different start or destination."
        case let .http(status, message):
            if let message, let plain = Self.explain(message) { return plain }
            if let message, !message.isEmpty { return message }
            if status == 429 { return "Too many requests. Please wait a moment and try again." }
            if status >= 500 { return "The timetable service is unavailable right now (\(status))." }
            return "Request failed (\(status))."
        case let .decoding(detail): return "Unexpected response from the timetable service. \(detail)"
        }
    }
}

/// Client for the BVG HAFAS REST API (https://v6.bvg.transport.rest), which serves
/// BVG and VBB timetables and real-time data for Berlin.
public final class BVGClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://v6.bvg.transport.rest")!

    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL = BVGClient.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: Locations

    /// Stops, addresses and points of interest matching `query`.
    public func searchLocations(
        _ query: String,
        results: Int = 10,
        stopsOnly: Bool = false,
        withLines: Bool = true
    ) async throws -> [Place] {
        try await get("/locations", [
            .init(name: "query", value: query),
            .init(name: "results", value: String(results)),
            .init(name: "stops", value: "true"),
            .init(name: "addresses", value: stopsOnly ? "false" : "true"),
            .init(name: "poi", value: stopsOnly ? "false" : "true"),
            .init(name: "fuzzy", value: "true"),
            .init(name: "linesOfStops", value: withLines ? "true" : "false"),
        ])
    }

    /// One stop with the lines serving it.
    public func stop(id: String) async throws -> Place {
        try await get("/stops/\(Self.pathComponent(id))", [.init(name: "linesOfStops", value: "true")])
    }

    public func nearbyStops(
        near coordinate: Coordinate,
        results: Int = 10,
        maxDistance: Int = 1000,
        withLines: Bool = false
    ) async throws -> [Place] {
        try await get("/locations/nearby", [
            .init(name: "latitude", value: String(coordinate.latitude)),
            .init(name: "longitude", value: String(coordinate.longitude)),
            .init(name: "results", value: String(results)),
            .init(name: "distance", value: String(maxDistance)),
            .init(name: "linesOfStops", value: withLines ? "true" : "false"),
        ])
    }

    // MARK: Departures

    public func departures(
        stopId: String,
        when: Date? = nil,
        duration minutes: Int = 30,
        results: Int? = nil,
        remarks: Bool = false
    ) async throws -> [Departure] {
        var query: [URLQueryItem] = [
            .init(name: "duration", value: String(minutes)),
            .init(name: "remarks", value: remarks ? "true" : "false"),
        ]
        if let when { query.append(.init(name: "when", value: Self.timestamp(when))) }
        if let results { query.append(.init(name: "results", value: String(results))) }
        let response: DeparturesResponse = try await get("/stops/\(Self.pathComponent(stopId))/departures", query)
        return response.departures
    }

    // MARK: Journeys

    public enum TimeReference: Sendable {
        case departure(Date)
        case arrival(Date)
    }

    public enum Page: Sendable {
        case earlier(String)
        case later(String)
    }

    public func journeys(
        from origin: Place,
        to destination: Place,
        time: TimeReference? = nil,
        page: Page? = nil,
        results: Int = 5,
        excluding excludedProducts: Set<Product> = [],
        walkingSpeed: WalkingSpeed? = nil,
        preferences: ConnectionPreferences? = nil,
        remarks: Bool = false,
        tickets: Bool = false,
        maxWalkToStop: Int = 2000,
        polylines: Bool = true
    ) async throws -> JourneysResponse {
        // The service answers this with a confusing "no stations found close to the address" (H9220).
        if Self.isSamePlace(origin, destination) { throw BVGError.sameStartAndDestination }
        func search(_ origin: Place, _ destination: Place, _ preferences: ConnectionPreferences?) async throws -> JourneysResponse {
            try await journeysAddingWalks(from: origin, to: destination, time: time, page: page, results: results,
                                          excluding: excludedProducts, walkingSpeed: walkingSpeed, preferences: preferences,
                                          remarks: remarks, tickets: tickets, maxWalkToStop: maxWalkToStop, polylines: polylines)
        }
        do {
            return try await search(origin, destination, preferences)
        } catch let error as BVGError where error.isUnknownStop {
            // Look the stops up again by name and ask once more. The answer doesn't say which one it meant.
            let start = await currentStop(for: origin)
            let end = await currentStop(for: destination)
            var changed = preferences
            var via: Place?
            if let kept = preferences?.via { via = await currentStop(for: kept) }
            if let via { changed?.via = via }
            let from = start ?? origin, to = end ?? destination
            var failure = error
            if start != nil || end != nil || via != nil {
                do { return try await search(from, to, changed) }
                catch let again as BVGError where again.isUnknownStop { failure = again }
            }
            // Still unknown: search from where the stop is instead of by its id. The start first, so the
            // other end stays the stop that was picked.
            let here = Self.byPosition(from), there = Self.byPosition(to)
            for pair in [(here, Optional(to)), (Optional(from), there), (here, there)] {
                guard let a = pair.0, let b = pair.1 else { continue }
                do { return try await search(a, b, changed) }
                catch let again as BVGError where again.isUnknownStop { failure = again }
            }
            throw failure
        }
    }

    /// A stop as a plain position, which the timetable understands without knowing the stop's id.
    static func byPosition(_ place: Place) -> Place? {
        guard place.isStop, let coordinate = place.coordinate else { return nil }
        return Place(kind: .location, id: "", name: place.name, coordinate: coordinate)
    }

    /// The stop as the timetable knows it now, when that is under another id; else nil.
    private func currentStop(for place: Place) async -> Place? {
        guard place.isStop else { return nil }
        let found = (try? await searchLocations(place.name, results: 8, stopsOnly: true)) ?? []
        return Self.sameStop(as: place, in: found)
    }

    /// The timetable's stop for a saved one whose id it no longer lists under that name and spot; nil when
    /// the saved one is still right. Throws when the timetable can't be asked.
    public func currentVersion(of place: Place) async throws -> Place? {
        guard place.isStop, place.coordinate != nil else { return nil }
        return Self.sameStop(as: place, in: try await searchLocations(place.name, results: 8, stopsOnly: true))
    }

    /// Among `found`, the stop meant by `place`, if it has another id: the one with its name, near where it was.
    static func sameStop(as place: Place, in found: [Place]) -> Place? {
        let key = StationName.key(place.name)
        let named = found.filter { stop in
            guard stop.isStop, StationName.key(stop.name) == key else { return false }
            guard let a = place.coordinate, let b = stop.coordinate else { return true }
            return a.distance(to: b) < 1000
        }
        // Still known under its own id: the fault is elsewhere.
        if named.contains(where: { $0.id == place.id }) { return nil }
        return named.first
    }

    private func journeysAddingWalks(
        from origin: Place,
        to destination: Place,
        time: TimeReference?,
        page: Page?,
        results: Int,
        excluding excludedProducts: Set<Product>,
        walkingSpeed: WalkingSpeed?,
        preferences: ConnectionPreferences?,
        remarks: Bool,
        tickets: Bool,
        maxWalkToStop: Int,
        polylines: Bool
    ) async throws -> JourneysResponse {
        do {
            return try await searchJourneys(from: origin, to: destination, time: time, page: page, results: results,
                                            excluding: excludedProducts, walkingSpeed: walkingSpeed,
                                            preferences: preferences, remarks: remarks, tickets: tickets, polylines: polylines)
        } catch let error as BVGError where error.isNoStopNearAddress {
            // The service only looks for stops a short walk from an address. Start or end at the
            // nearest stop within the walk the user allows instead, and add the walk to or from it.
            var start: (stop: Place, distance: Int)?
            var end: (stop: Place, distance: Int)?
            var noStop: Error?
            do { start = try await nearestStop(for: origin, within: maxWalkToStop) } catch { noStop = error }
            do { end = try await nearestStop(for: destination, within: maxWalkToStop) } catch { noStop = error }
            guard start != nil || end != nil else { throw noStop ?? error }
            let speed = walkingSpeed ?? .normal
            // The service doesn't say which end it means, so one is replaced first, and both only if needed.
            var tries = [(start, end)]
            if start != nil, end != nil { tries = [(start, nil), (nil, end), (start, end)] }
            var failure: Error = noStop ?? error
            for (start, end) in tries {
                // The walk takes time: the ride leaves that much later, or arrives that much earlier.
                let before = start.map { speed.duration(forMeters: Double($0.distance)) } ?? 0
                let after = end.map { speed.duration(forMeters: Double($0.distance)) } ?? 0
                let moved: TimeReference? = switch time {
                case let .departure(date): .departure(date.addingTimeInterval(before))
                case let .arrival(date): .arrival(date.addingTimeInterval(-after))
                case nil: before > 0 ? .departure(Date.now.addingTimeInterval(before)) : nil
                }
                do {
                    var response = try await searchJourneys(from: start?.stop ?? origin, to: end?.stop ?? destination,
                                                            time: moved, page: page, results: results,
                                                            excluding: excludedProducts, walkingSpeed: walkingSpeed,
                                                            preferences: preferences, remarks: remarks,
                                                            tickets: tickets, polylines: polylines)
                    response.journeys = response.journeys.map { journey in
                        Self.addingWalks(to: journey, from: start.map { (origin, $0.stop, $0.distance) },
                                         to: end.map { ($0.stop, destination, $0.distance) }, speed: speed)
                    }
                    return response
                } catch let again as BVGError where again.isNoStopNearAddress {
                    failure = again
                }
            }
            throw failure
        }
    }

    /// The nearest stop to an address or position, when the place isn't a stop itself.
    private func nearestStop(for place: Place, within metres: Int) async throws -> (stop: Place, distance: Int)? {
        guard !place.isStop, let coordinate = place.coordinate else { return nil }
        guard let stop = try await nearbyStops(near: coordinate, results: 1, maxDistance: metres).first else {
            throw BVGError.noStopNear(place.name, metres: metres)
        }
        let distance = stop.distance ?? stop.coordinate.map { Int(coordinate.distance(to: $0)) } ?? 0
        return (stop, distance)
    }

    /// Whether two places are the same: the same stop, or within 100 m of each other.
    static func isSamePlace(_ a: Place, _ b: Place) -> Bool {
        if a.id == b.id, !a.id.isEmpty { return true }
        guard let ca = a.coordinate, let cb = b.coordinate else { return false }
        return ca.distance(to: cb) < 100
    }

    /// The journey with a walk from the address to its first stop and from its last stop to the
    /// address, timed at `speed`.
    static func addingWalks(to journey: Journey, from start: (Place, Place, Int)?, to end: (Place, Place, Int)?,
                            speed: WalkingSpeed) -> Journey {
        func walk(address: Place, stop: Place, metres: Int) -> AddedWalks.Walk {
            .init(address: address, stop: stop, metres: metres, seconds: speed.duration(forMeters: Double(metres)))
        }
        return journey.adding(AddedWalks(start: start.map { walk(address: $0.0, stop: $0.1, metres: $0.2) },
                                         end: end.map { walk(address: $0.1, stop: $0.0, metres: $0.2) }))
    }

    private func searchJourneys(
        from origin: Place,
        to destination: Place,
        time: TimeReference?,
        page: Page?,
        results: Int,
        excluding excludedProducts: Set<Product>,
        walkingSpeed: WalkingSpeed?,
        preferences: ConnectionPreferences?,
        remarks: Bool,
        tickets: Bool,
        polylines: Bool
    ) async throws -> JourneysResponse {
        var query = origin.journeyQueryItems(prefix: "from") + destination.journeyQueryItems(prefix: "to")
        // Products are all included by default; e.g. exclude .express to stay within VBB fares.
        let excluded = excludedProducts.union(preferences?.avoid ?? [])
        for product in Product.allCases where excluded.contains(product) {
            query.append(.init(name: product.rawValue, value: "false"))
        }
        query += [
            .init(name: "results", value: String(results)),
            // Stopovers tell the boarding advisor which way the train is running.
            .init(name: "stopovers", value: "true"),
            // Route shapes are most of the answer; a list of connections can do without them.
            .init(name: "polylines", value: polylines ? "true" : "false"),
            .init(name: "remarks", value: remarks ? "true" : "false"),
            .init(name: "tickets", value: tickets ? "true" : "false"),
        ]
        if let walkingSpeed { query.append(.init(name: "walkingSpeed", value: walkingSpeed.apiPreset)) }
        query += preferences?.queryItems ?? []
        switch page {
        case let .earlier(ref): query.append(.init(name: "earlierThan", value: ref))
        case let .later(ref): query.append(.init(name: "laterThan", value: ref))
        case nil:
            switch time {
            case let .departure(date): query.append(.init(name: "departure", value: Self.timestamp(date)))
            case let .arrival(date): query.append(.init(name: "arrival", value: Self.timestamp(date)))
            case nil: break
            }
        }
        return try await get("/journeys", query)
    }

    /// The same journey with current delays, platforms and cancellations. `walks` are the ones Flink
    /// added to it, which the timetable doesn't know and which are put back. The server now and then refuses
    /// a token it gave out itself; with the journey as `known`, its rides are then searched for again.
    public func refreshJourney(token: String, keeping walks: AddedWalks? = nil, remarks: Bool = false, tickets: Bool = false,
                               known: Journey? = nil) async throws -> Journey {
        do {
            return try await reloadJourney(token: token, keeping: walks, remarks: remarks, tickets: tickets, known: known)
        } catch let error as BVGError {
            guard case let .http(status, _) = error, (400..<500).contains(status), status != 429,
                  StopTrips.Token(token) == nil, let known else { throw error }
            if var found = try? await sameRides(as: known.withoutAddedWalks, remarks: remarks, tickets: tickets) {
                found.refreshToken = token
                return found.adding(walks)
            }
            // The search doesn't list these rides (any more): each one's own run still has its times.
            guard var followed = await followingRuns(known) else { throw error }
            followed.refreshToken = token
            return followed
        }
    }

    /// `journey` with the current times of each ride, read from the run of its vehicle. nil unless every
    /// ride could be read.
    private func followingRuns(_ journey: Journey) async -> Journey? {
        var journey = journey
        let rides = journey.legs.indices.filter { journey.legs[$0].isTransit }
        guard !rides.isEmpty else { return nil }
        for index in rides {
            var leg = journey.legs[index]
            guard let id = leg.tripId, let stops = try? await trip(id: id).stopovers,
                  let start = stops.firstIndex(where: { StopID.same($0.stop.id, leg.origin.id) }),
                  let end = stops[start...].dropFirst().firstIndex(where: { StopID.same($0.stop.id, leg.destination.id) })
            else { return nil }
            let from = stops[start], to = stops[end]
            leg.departure = from.departure ?? from.plannedDeparture ?? leg.departure
            leg.plannedDeparture = from.plannedDeparture ?? leg.plannedDeparture
            leg.departureDelay = from.departureDelay
            leg.departurePlatform = from.departurePlatform ?? leg.departurePlatform
            leg.arrival = to.arrival ?? to.plannedArrival ?? leg.arrival
            leg.plannedArrival = to.plannedArrival ?? leg.plannedArrival
            leg.arrivalDelay = to.arrivalDelay
            leg.arrivalPlatform = to.arrivalPlatform ?? leg.arrivalPlatform
            leg.cancelled = from.cancelled || to.cancelled
            leg.stopovers = Array(stops[start...end])
            journey.legs[index] = leg
        }
        return journey
    }

    private func sameRides(as journey: Journey, remarks: Bool, tickets: Bool) async throws -> Journey? {
        guard let first = journey.legs.first, let last = journey.legs.last, !journey.transitLegs.isEmpty,
              let start = first.plannedDeparture ?? first.departure else { return nil }
        // From a little earlier: the walk to the first ride may be timed differently this time.
        let found = try await journeys(from: first.origin, to: last.destination,
                                       time: .departure(start.addingTimeInterval(-10 * 60)), results: 8,
                                       remarks: remarks, tickets: tickets)
        return found.journeys.first { Self.haveSameRides($0, journey) }
    }

    static func haveSameRides(_ a: Journey, _ b: Journey) -> Bool {
        func rides(_ journey: Journey) -> [String] {
            journey.transitLegs.map { "\($0.line?.name ?? "") \(($0.plannedDeparture ?? $0.departure)?.timeIntervalSince1970 ?? 0)" }
        }
        return rides(a) == rides(b)
    }

    private func reloadJourney(token: String, keeping walks: AddedWalks?, remarks: Bool, tickets: Bool,
                               known: Journey?) async throws -> Journey {
        if let trip = StopTrips.Token(token) {
            // Each part falls back on its own rides when the timetable refuses its token.
            var journey = try await refresh(trip, remarks: remarks, known: known)
            journey.refreshToken = token
            return journey
        }
        let response: JourneyResponse = try await get("/journeys/\(Self.pathComponent(token))", [
            .init(name: "stopovers", value: "true"),
            .init(name: "polylines", value: "true"),
            .init(name: "remarks", value: remarks ? "true" : "false"),
            .init(name: "tickets", value: tickets ? "true" : "false"),
        ])
        var journey = response.journey
        // Keep the token the journey was found with, so it stays the same journey for the history.
        journey.refreshToken = token
        return journey.adding(walks)
    }

    // MARK: Trips & map

    /// A single vehicle run with all its stops and its route shape.
    public func trip(id: String) async throws -> Leg {
        let response: TripResponse = try await get("/trips/\(Self.pathComponent(id))", [
            .init(name: "stopovers", value: "true"),
            .init(name: "polyline", value: "true"),
            .init(name: "remarks", value: "false"),
        ])
        return response.trip
    }

    /// Vehicles currently inside a bounding box.
    public func radar(
        north: Double,
        west: Double,
        south: Double,
        east: Double,
        results: Int = 256
    ) async throws -> [Movement] {
        let response: RadarResponse = try await get("/radar", [
            .init(name: "north", value: String(north)),
            .init(name: "west", value: String(west)),
            .init(name: "south", value: String(south)),
            .init(name: "east", value: String(east)),
            .init(name: "results", value: String(results)),
            .init(name: "frames", value: "1"),
            .init(name: "polylines", value: "false"),
        ])
        return response.movements
    }

    // MARK: Plumbing

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        // Only the standard address is switched between the two services; a client made for a
        // test or another address asks exactly that.
        guard baseURL == Self.defaultBaseURL else {
            do { return try await get(path, query, from: baseURL, attempts: 3) }
            catch { return try saved(path, query, after: error) }
        }
        let servers = TimetableServers.shared.order()
        if let stale = TimetableServers.shared.serverToProbe() {
            let session = self.session
            Task.detached(priority: .background) { await Self.probe(stale, using: session) }
        }
        var lastError: Error = BVGError.badURL
        for (index, server) in servers.enumerated() {
            let last = index == servers.count - 1
            do {
                let started = Date()
                // A server that stays silent for 10 s isn't waited for when another one can be asked.
                let result: T = try await get(path, query, from: server, attempts: servers.count == 1 ? 3 : (last ? 2 : 1),
                                              timeout: last ? 20 : 10)
                TimetableServers.shared.record(server, seconds: Date().timeIntervalSince(started))
                return result
            } catch {
                // "I don't know this stop" from the first server is what the caller can act on; a second one that is
                // down as well must not hide it.
                if (lastError as? BVGError)?.isUnknownStop != true { lastError = error }
                if TimetableServers.isServerFault(error) { TimetableServers.shared.recordFailure(server) }
                if last || TimetableServers.isPhoneOffline(error) || !TimetableServers.shouldFailOver(after: error, path: path) { break }
            }
        }
        // Only once no server could be reached: a slow one alone is no reason to show old times.
        return try saved(path, query, after: lastError)
    }

    /// The saved answer to the same request when the failure means there is no connection, else the failure.
    private func saved<T: Decodable>(_ path: String, _ query: [URLQueryItem], after error: Error) throws -> T {
        // Not an answer from hours ago: its departure times are long past.
        guard OfflineCache.isCacheable(path: path), OfflineCache.isOffline(error),
              let key = Self.url(baseURL, path, query)?.absoluteString,
              let saved = OfflineCache.shared.load(key: key), Date().timeIntervalSince(saved.saved) < OfflineCache.maxAge,
              let decoded = try? JSONDecoder.transit.decode(T.self, from: saved.data) else { throw error }
        OfflineCache.shared.notify(saved.saved)
        return decoded
    }

    private static func url(_ base: URL, _ path: String, _ query: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.percentEncodedPath = components.percentEncodedPath + path
        components.queryItems = query.isEmpty ? nil : query
        // URLComponents leaves "+" unencoded, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    /// A small request to a server that hasn't been used for a while, to learn whether it has recovered.
    static func probe(_ server: URL, using session: URLSession) async {
        guard var components = URLComponents(url: server, resolvingAgainstBaseURL: false) else { return }
        components.path = "/stops/900078101/departures"
        components.queryItems = [.init(name: "duration", value: "10"), .init(name: "results", value: "3")]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let started = Date()
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                TimetableServers.shared.record(server, seconds: Date().timeIntervalSince(started))
            } else {
                TimetableServers.shared.recordFailure(server)
            }
        } catch {
            TimetableServers.shared.recordFailure(server)
        }
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem], from base: URL, attempts: Int, timeout: TimeInterval = 20) async throws -> T {
        guard let url = Self.url(base, path, query), let keyURL = Self.url(baseURL, path, query) else { throw BVGError.badURL }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout

        let cacheable = OfflineCache.isCacheable(path: path)
        // Saved answers are kept per request, not per server.
        let key = keyURL.absoluteString
        let started = Date()
        let (data, response) = try await Self.fetch(request, using: session, attempts: attempts)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.message
            throw BVGError.http(status: http.statusCode, message: message)
        }
        let fetched = Date()
        do {
            let decoded = try JSONDecoder.transit.decode(T.self, from: data)
            RequestTimings.shared.record(path: path, bytes: data.count,
                                         network: fetched.timeIntervalSince(started), decoding: Date().timeIntervalSince(fetched),
                                         server: baseURL == Self.defaultBaseURL ? TimetableServers.name(of: base) : nil)
            if cacheable { OfflineCache.shared.store(data, key: key) }
            OfflineCache.shared.notify(nil)
            return decoded
        } catch {
            throw BVGError.decoding(String(describing: error))
        }
    }

    private struct ErrorBody: Decodable { var message: String? }

    /// The free timetable service now and then answers 502/503/504 or drops a connection for a
    /// moment. Asking again a second later usually works, so try up to three times. A request that ran into
    /// its time limit isn't asked again: the wait was long enough already.
    static func fetch(_ request: URLRequest, using session: URLSession, attempts: Int = 3) async throws -> (Data, URLResponse) {
        var attempt = 1
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, [502, 503, 504].contains(http.statusCode), attempt < attempts {
                    try await Task.sleep(for: .milliseconds(600 * attempt))
                    attempt += 1
                    continue
                }
                return (data, response)
            } catch let error as URLError where error.code == .cancelled {
                // A screen that went away: callers tell this apart from a failure.
                throw CancellationError()
            } catch let error as URLError where attempt < attempts
                && [.networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code) {
                try await Task.sleep(for: .milliseconds(600 * attempt))
                attempt += 1
            }
        }
    }

    static func timestamp(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970))
    }

    /// Trip ids contain "|" and other characters that must be escaped in a path.
    static func pathComponent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

extension JSONDecoder {
    /// A decoder for API responses, whose dates are ISO 8601 with a UTC offset.
    public static var transit: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = TransitDate.parse(string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date: \(string)")
        }
        return decoder
    }
}

enum TransitDate {
    // Made once: creating a formatter per date was a large part of decoding a departure board.
    // ISO8601DateFormatter is safe to use from several threads.
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func parse(_ string: String) -> Date? {
        fast(string) ?? plain.date(from: string) ?? fractional.date(from: string)
    }

    /// Reads "2026-12-21T08:05:00+01:00" (or with "Z") digit by digit: an answer holds thousands of
    /// dates, and the formatters take most of the time of reading it. Nil for any other form.
    static func fast(_ string: String) -> Date? {
        var string = string
        return string.withUTF8 { b -> Date? in
            guard b.count == 25 || b.count == 20 else { return nil }
            func number(_ at: Int, _ length: Int) -> Int? {
                var value = 0
                for i in at..<(at + length) {
                    guard b[i] >= 48, b[i] <= 57 else { return nil }
                    value = value * 10 + Int(b[i] - 48)
                }
                return value
            }
            guard b[4] == 45, b[7] == 45, b[10] == 84, b[13] == 58, b[16] == 58,
                  let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
                  let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
                  year >= 1970, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            guard day >= 1, day <= lengths[month - 1] else { return nil }
            var offset = 0
            if b.count == 25 {
                guard b[19] == 43 || b[19] == 45, b[22] == 58, let h = number(20, 2), let m = number(23, 2), h < 24, m < 60 else { return nil }
                offset = (h * 3600 + m * 60) * (b[19] == 43 ? 1 : -1)
            } else if b[19] != 90 {
                return nil
            }
            // Days since 1970, with the year counted from March so the leap day comes last.
            let y = month <= 2 ? year - 1 : year
            let era = y / 400, yearOfEra = y - era * 400
            let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
            let days = era * 146_097 + dayOfEra - 719_468
            return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3600 + minute * 60 + second - offset))
        }
    }
}

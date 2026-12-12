import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum BVGError: LocalizedError, Sendable {
    case badURL
    case http(status: Int, message: String?)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .badURL: return "Invalid request."
        case let .http(status, message):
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
        stopsOnly: Bool = false
    ) async throws -> [Place] {
        try await get("/locations", [
            .init(name: "query", value: query),
            .init(name: "results", value: String(results)),
            .init(name: "stops", value: "true"),
            .init(name: "addresses", value: stopsOnly ? "false" : "true"),
            .init(name: "poi", value: stopsOnly ? "false" : "true"),
            .init(name: "fuzzy", value: "true"),
            .init(name: "linesOfStops", value: "true"),
        ])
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
        tickets: Bool = false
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
            .init(name: "polylines", value: "true"),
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

    /// The same journey with current delays, platforms and cancellations.
    public func refreshJourney(token: String, remarks: Bool = false, tickets: Bool = false) async throws -> Journey {
        let response: JourneyResponse = try await get("/journeys/\(Self.pathComponent(token))", [
            .init(name: "stopovers", value: "true"),
            .init(name: "polylines", value: "true"),
            .init(name: "remarks", value: remarks ? "true" : "false"),
            .init(name: "tickets", value: tickets ? "true" : "false"),
        ])
        var journey = response.journey
        // Keep the token the journey was found with, so it stays the same journey for the history.
        journey.refreshToken = token
        return journey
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
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw BVGError.badURL
        }
        components.percentEncodedPath = components.percentEncodedPath + path
        components.queryItems = query.isEmpty ? nil : query
        // URLComponents leaves "+" unencoded, which servers read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw BVGError.badURL }

        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20

        let (data, response) = try await Self.fetch(request, using: session)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.message
            throw BVGError.http(status: http.statusCode, message: message)
        }
        do {
            return try JSONDecoder.transit.decode(T.self, from: data)
        } catch {
            throw BVGError.decoding(String(describing: error))
        }
    }

    private struct ErrorBody: Decodable { var message: String? }

    /// The free timetable service now and then answers 502/503/504 or drops a connection for a
    /// moment. Asking again a second later usually works, so try up to three times.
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
            } catch let error as URLError where attempt < attempts
                && [.timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code) {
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
    static func parse(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }
}

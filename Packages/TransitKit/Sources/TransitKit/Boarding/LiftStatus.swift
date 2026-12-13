import Foundation

/// A lift or escalator at a Deutsche Bahn station, with its live state, from the FaSta API.
public struct Facility: Decodable, Hashable, Sendable {
    public enum State: String, Decodable, Sendable {
        case active = "ACTIVE", inactive = "INACTIVE", unknown = "UNKNOWN"
    }

    public var equipmentNumber: Int?
    public var kind: ExitKind
    public var description: String?
    public var coordinate: Coordinate?
    public var state: State
    /// Why it is out of order, e.g. "under maintenance".
    public var stateExplanation: String?
    public var stationNumber: Int?
    public var source: Source = .deutscheBahn
    /// The station or place the lift belongs to, when the source says.
    public var stationName: String?

    public enum Source: String, Sendable { case deutscheBahn, accessibilityCloud }

    public init(equipmentNumber: Int? = nil, kind: ExitKind, description: String? = nil, coordinate: Coordinate? = nil,
                state: State, stateExplanation: String? = nil, stationNumber: Int? = nil, source: Source = .deutscheBahn, stationName: String? = nil) {
        self.source = source
        self.stationName = stationName
        self.equipmentNumber = equipmentNumber
        self.kind = kind
        self.description = description
        self.coordinate = coordinate
        self.state = state
        self.stateExplanation = stateExplanation
        self.stationNumber = stationNumber
    }

    private enum CodingKeys: String, CodingKey {
        case equipmentnumber, type, description, geocoordX, geocoordY, state, stateExplanation, stationnumber
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        equipmentNumber = try? c.decodeIfPresent(Int.self, forKey: .equipmentnumber)
        kind = (try? c.decode(String.self, forKey: .type)) == "ESCALATOR" ? .escalator : .elevator
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        if let longitude = try? c.decodeIfPresent(Double.self, forKey: .geocoordX),
           let latitude = try? c.decodeIfPresent(Double.self, forKey: .geocoordY) {
            coordinate = Coordinate(latitude: latitude, longitude: longitude)
        }
        state = (try? c.decodeIfPresent(State.self, forKey: .state)) ?? .unknown
        stateExplanation = try? c.decodeIfPresent(String.self, forKey: .stateExplanation)
        stationNumber = try? c.decodeIfPresent(Int.self, forKey: .stationnumber)
    }

    public var isOutOfOrder: Bool { state == .inactive }

    /// "Lift out of order (under maintenance)".
    public var headline: String {
        let name = kind == .escalator ? "Escalator" : "Lift"
        var text = "\(name) out of order"
        if let reason = stateExplanation, !reason.isEmpty, reason.lowercased() != "not available" {
            text += " (\(reason))"
        }
        return text
    }
}

/// Keys for the Deutsche Bahn API Marketplace, entered by the user in Settings.
public struct DBCredentials: Hashable, Sendable {
    public var clientId: String
    public var apiKey: String

    public init(clientId: String, apiKey: String) {
        self.clientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isComplete: Bool { !clientId.isEmpty && !apiKey.isEmpty }
}

/// The live state of lifts and escalators at Deutsche Bahn stations (S-Bahn, regional trains).
public struct FaStaClient: Sendable {
    public enum Failure: LocalizedError {
        case unauthorized, status(Int)

        public var errorDescription: String? {
            switch self {
            case .unauthorized: return "Deutsche Bahn didn't accept the keys. Check the Client ID and API Key, and that the app is subscribed to FaSta."
            case let .status(code): return "Deutsche Bahn answered with error \(code)."
            }
        }
    }

    public static let baseURL = URL(string: "https://apis.deutschebahn.com/db-api-marketplace/apis/fasta/v2/facilities")!

    public var credentials: DBCredentials
    public var session: URLSession

    public init(credentials: DBCredentials, session: URLSession = .shared) {
        self.credentials = credentials
        self.session = session
    }

    /// Lifts and escalators within about `radius` metres of `center`.
    public func facilities(near center: Coordinate, radius: Double = 250) async throws -> [Facility] {
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "type", value: "ELEVATOR,ESCALATOR"),
            .init(name: "area", value: Self.area(around: center, radius: radius)),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(credentials.clientId, forHTTPHeaderField: "DB-Client-Id")
        request.setValue(credentials.apiKey, forHTTPHeaderField: "DB-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 { throw Failure.unauthorized }
            // No facilities in the area comes back as 404 from some versions of the API.
            if http.statusCode == 404 { return [] }
            if !(200..<300).contains(http.statusCode) { throw Failure.status(http.statusCode) }
        }
        return try JSONDecoder().decode([Facility].self, from: data)
    }

    /// "lon1,lat1,lon2,lat2" for a box around `center`.
    static func area(around center: Coordinate, radius: Double) -> String {
        let dLat = radius / 110_540
        let dLon = radius / (111_320 * cos(center.latitude * .pi / 180))
        return String(format: "%.5f,%.5f,%.5f,%.5f",
                      center.longitude - dLon, center.latitude - dLat, center.longitude + dLon, center.latitude + dLat)
    }
}

public enum LiftStatus {
    /// The facility behind `exit`, out of order: matched by its Deutsche Bahn number when the
    /// exit data has one, else the same kind within `radius` metres of the exit.
    public static func outage(for exit: PlatformExit, in facilities: [Facility], radius: Double = 30) -> Facility? {
        guard exit.kind == .elevator || exit.kind == .escalator else { return nil }
        return match(exit, in: facilities, radius: radius).flatMap { $0.isOutOfOrder ? $0 : nil }
    }

    /// The facility behind `exit`, whatever its state.
    public static func match(_ exit: PlatformExit, in facilities: [Facility], radius: Double = 30) -> Facility? {
        let numbers = Set(exit.id.split(separator: "-").compactMap { part -> Int? in
            part.hasPrefix("db") ? Int(part.dropFirst(2)) : nil
        })
        if let byNumber = facilities.first(where: { $0.equipmentNumber.map(numbers.contains) ?? false }) {
            return byNumber
        }
        guard let point = exit.coordinate else { return nil }
        return facilities
            .filter { $0.kind == exit.kind && $0.coordinate != nil }
            .map { ($0, distance(point, $0.coordinate!)) }
            .filter { $0.1 <= radius }
            .min { $0.1 < $1.1 }?.0
    }

    static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let dy = (b.latitude - a.latitude) * 110_540
        let dx = (b.longitude - a.longitude) * 111_320 * cos(a.latitude * .pi / 180)
        return (dx * dx + dy * dy).squareRoot()
    }
}

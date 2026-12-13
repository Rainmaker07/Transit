import Foundation

/// Live state of lifts and escalators from accessibility.cloud (Sozialhelden), which also covers
/// stations that Deutsche Bahn does not run, such as U-Bahn. Needs a free app token.
public struct AccessibilityCloudClient: Sendable {
    public enum Failure: LocalizedError {
        case unauthorized, status(Int)

        public var errorDescription: String? {
            switch self {
            case .unauthorized: return "accessibility.cloud didn't accept the token. Check that you copied the whole app token."
            case let .status(code): return "accessibility.cloud answered with error \(code)."
            }
        }
    }

    public static let baseURL = URL(string: "https://accessibility-cloud-v2.freetls.fastly.net/equipment-infos.json")!

    public var token: String
    public var session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    public var isComplete: Bool { !token.isEmpty }

    /// Lifts and escalators within `radius` metres (at most 10 000) of `center`.
    public func facilities(near center: Coordinate, radius: Double = 250) async throws -> [Facility] {
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "appToken", value: token),
            .init(name: "latitude", value: String(center.latitude)),
            .init(name: "longitude", value: String(center.longitude)),
            .init(name: "accuracy", value: String(min(radius, 10_000))),
            .init(name: "limit", value: "200"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 { throw Failure.unauthorized }
            if http.statusCode == 404 { return [] }
            if !(200..<300).contains(http.statusCode) { throw Failure.status(http.statusCode) }
        }
        return Self.parse(data)
    }

    /// Reads the GeoJSON answer. Entries that aren't lifts or escalators are skipped.
    public static func parse(_ data: Data) -> [Facility] {
        guard let root = try? JSONDecoder().decode(Collection.self, from: data) else { return [] }
        return root.features.compactMap { feature in
            let p = feature.properties
            let kind: ExitKind
            switch p.category?.lowercased() {
            case "elevator", "lift": kind = .elevator
            case "escalator": kind = .escalator
            default: return nil
            }
            let state: Facility.State = p.isWorking.map { $0 ? .active : .inactive } ?? .unknown
            var coordinate: Coordinate?
            if let c = feature.geometry?.coordinates, c.count >= 2 { coordinate = Coordinate(latitude: c[1], longitude: c[0]) }
            return Facility(equipmentNumber: p.originalId.flatMap { Int($0) }, kind: kind, description: p.description,
                            coordinate: coordinate, state: state, source: .accessibilityCloud)
        }
    }

    /// Facilities from both sources, without the same lift twice: a Deutsche Bahn entry wins over an
    /// accessibility.cloud entry of the same kind within `radius` metres.
    public static func merge(_ primary: [Facility], _ extra: [Facility], radius: Double = 20) -> [Facility] {
        var result = primary
        for item in extra {
            let duplicate = primary.contains { other in
                other.kind == item.kind
                    && (other.equipmentNumber != nil && other.equipmentNumber == item.equipmentNumber
                        || (other.coordinate != nil && item.coordinate != nil
                            && LiftStatus.distance(other.coordinate!, item.coordinate!) <= radius))
            }
            if !duplicate { result.append(item) }
        }
        return result
    }

    private struct Collection: Decodable { var features: [Feature] }
    private struct Feature: Decodable {
        var geometry: Geometry?
        var properties: Properties
    }
    private struct Geometry: Decodable { var coordinates: [Double]? }
    private struct Properties: Decodable {
        var category: String?
        var originalId: String?
        var isWorking: Bool?
        var description: String?

        private enum Keys: String, CodingKey { case category, originalId, isWorking, description }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            category = try? c.decodeIfPresent(String.self, forKey: .category)
            originalId = try? c.decodeIfPresent(String.self, forKey: .originalId)
            isWorking = try? c.decodeIfPresent(Bool.self, forKey: .isWorking)
            description = try? c.decodeIfPresent(String.self, forKey: .description)
        }
    }
}

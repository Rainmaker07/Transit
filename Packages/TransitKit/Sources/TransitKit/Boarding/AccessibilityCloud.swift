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

    /// One answer of the service: the lifts and escalators in it, how many entries it held in all
    /// (other kinds of equipment too) and how many the search matches.
    public struct Page: Sendable {
        public var facilities: [Facility]
        public var entries: Int
        public var total: Int?
    }

    /// Lifts and escalators within `radius` metres (at most 10 000) of `center`.
    public func facilities(near center: Coordinate, radius: Double = 250, limit: Int = 200) async throws -> [Facility] {
        try await page(near: center, radius: radius, limit: limit, skip: 0).facilities
    }

    public func page(near center: Coordinate, radius: Double, limit: Int, skip: Int) async throws -> Page {
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "appToken", value: token),
            .init(name: "latitude", value: String(center.latitude)),
            .init(name: "longitude", value: String(center.longitude)),
            .init(name: "accuracy", value: String(min(radius, 10_000))),
            .init(name: "limit", value: String(limit)),
            .init(name: "skip", value: String(skip)),
            .init(name: "includeRelated", value: "placeInfo"),
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 { throw Failure.unauthorized }
            if http.statusCode == 404 { return Page(facilities: [], entries: 0, total: 0) }
            if !(200..<300).contains(http.statusCode) { throw Failure.status(http.statusCode) }
        }
        return Self.parsePage(data)
    }

    /// Centres of circles (10 km each) that together cover Berlin.
    public static let berlinCentres: [Coordinate] = [
        Coordinate(latitude: 52.520, longitude: 13.405),
        Coordinate(latitude: 52.600, longitude: 13.300),
        Coordinate(latitude: 52.600, longitude: 13.520),
        Coordinate(latitude: 52.440, longitude: 13.300),
        Coordinate(latitude: 52.440, longitude: 13.520),
        Coordinate(latitude: 52.520, longitude: 13.170),
        Coordinate(latitude: 52.520, longitude: 13.640),
    ]

    /// Every lift and escalator the service lists for Berlin, working or not, each once. A circle can
    /// hold more entries than one answer, so each is read page by page.
    public func berlin(pageSize: Int = 1000, maxPages: Int = 12) async throws -> [Facility] {
        var all: [Facility] = []
        for centre in Self.berlinCentres {
            var skip = 0
            for _ in 0..<maxPages {
                let page = try await self.page(near: centre, radius: 10_000, limit: pageSize, skip: skip)
                all = Self.merge(all, page.facilities, radius: 5)
                skip += page.entries
                if page.entries == 0 || page.entries < pageSize { break }
                if let total = page.total, skip >= total { break }
            }
        }
        return all
    }

    /// Reads the GeoJSON answer. Entries that aren't lifts or escalators are skipped.
    public static func parse(_ data: Data) -> [Facility] { parsePage(data).facilities }

    public static func parsePage(_ data: Data) -> Page {
        guard let root = try? JSONDecoder().decode(Collection.self, from: data) else {
            return Page(facilities: [], entries: 0, total: nil)
        }
        let names = root.related?.placeInfos?.compactMapValues { $0.properties?.name } ?? [:]
        let facilities: [Facility] = root.features.compactMap { feature in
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
                            coordinate: coordinate, state: state, source: .accessibilityCloud,
                            stationName: p.placeInfoId.flatMap { names[$0] })
        }
        return Page(facilities: facilities, entries: root.features.count, total: root.totalFeatureCount)
    }

    /// Facilities from both sources, without the same lift twice: a Deutsche Bahn entry wins over an
    /// accessibility.cloud entry of the same kind within `radius` metres.
    public static func merge(_ primary: [Facility], _ extra: [Facility], radius: Double = 20) -> [Facility] {
        // Sorted into squares a radius wide, so each entry is compared with its neighbours rather than with all.
        struct Square: Hashable { var x: Int, y: Int }
        func square(_ point: Coordinate) -> Square {
            // 60 km a degree of longitude at least, up to 57° north: a square is never narrower than the radius.
            Square(x: Int((point.longitude * 60_000 / radius).rounded(.down)),
                   y: Int((point.latitude * 110_540 / radius).rounded(.down)))
        }
        var placed: [Square: [Facility]] = [:]
        var numbered: [Int: [Facility]] = [:]
        for other in primary {
            if let point = other.coordinate { placed[square(point), default: []].append(other) }
            if let number = other.equipmentNumber { numbered[number, default: []].append(other) }
        }
        func isKnown(_ item: Facility) -> Bool {
            if let number = item.equipmentNumber, numbered[number, default: []].contains(where: {
                $0.kind == item.kind && ($0.coordinate == nil || item.coordinate == nil)
            }) { return true }
            guard let point = item.coordinate else { return false }
            let middle = square(point)
            for x in middle.x - 1...middle.x + 1 {
                for y in middle.y - 1...middle.y + 1 {
                    if placed[Square(x: x, y: y), default: []].contains(where: { other in
                        other.kind == item.kind && other.coordinate.map { $0.distance(to: point) <= radius } ?? false
                    }) { return true }
                }
            }
            return false
        }
        return primary + extra.filter { !isKnown($0) }
    }

    private struct Collection: Decodable {
        var features: [Feature]
        var related: Related?
        var totalFeatureCount: Int?
    }
    private struct Related: Decodable { var placeInfos: [String: PlaceInfo]? }
    private struct PlaceInfo: Decodable {
        var properties: PlaceProperties?
    }
    private struct PlaceProperties: Decodable {
        var name: String?
        private enum Keys: String, CodingKey { case name }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            name = try? c.decodeIfPresent(String.self, forKey: .name)
        }
    }
    private struct Feature: Decodable {
        var geometry: Geometry?
        var properties: Properties
    }
    private struct Geometry: Decodable { var coordinates: [Double]? }
    private struct Properties: Decodable {
        var category: String?
        var originalId: String?
        var placeInfoId: String?
        var isWorking: Bool?
        var description: String?

        private enum Keys: String, CodingKey { case category, originalId, placeInfoId, isWorking, description }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            category = try? c.decodeIfPresent(String.self, forKey: .category)
            originalId = try? c.decodeIfPresent(String.self, forKey: .originalId)
            placeInfoId = try? c.decodeIfPresent(String.self, forKey: .placeInfoId)
            isWorking = try? c.decodeIfPresent(Bool.self, forKey: .isWorking)
            description = try? c.decodeIfPresent(String.self, forKey: .description)
        }
    }
}

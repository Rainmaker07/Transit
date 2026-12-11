import Foundation

public enum Product: String, Codable, CaseIterable, Hashable, Sendable {
    case suburban, subway, tram, bus, ferry, express, regional

    public var displayName: String {
        switch self {
        case .suburban: return "S-Bahn"
        case .subway: return "U-Bahn"
        case .tram: return "Tram"
        case .bus: return "Bus"
        case .ferry: return "Ferry"
        case .express: return "Long distance"
        case .regional: return "Regional"
        }
    }

    /// Products that run on rails at a platform, where boarding position matters.
    public var hasPlatformPositions: Bool {
        switch self {
        case .suburban, .subway, .regional, .express: return true
        case .tram, .bus, .ferry: return false
        }
    }
}

public struct Line: Codable, Hashable, Sendable {
    public var id: String?
    public var name: String
    public var mode: String?
    public var product: Product?
    public var productName: String?

    public init(id: String? = nil, name: String, mode: String? = nil, product: Product? = nil, productName: String? = nil) {
        self.id = id
        self.name = name
        self.mode = mode
        self.product = product
        self.productName = productName
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, mode, product, productName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "?"
        mode = try c.decodeIfPresent(String.self, forKey: .mode)
        product = (try c.decodeIfPresent(String.self, forKey: .product)).flatMap(Product.init(rawValue:))
        productName = try c.decodeIfPresent(String.self, forKey: .productName)
    }
}

import Foundation

/// A vehicle position from the radar endpoint.
public struct Movement: Decodable, Hashable, Identifiable, Sendable {
    public var tripId: String
    public var direction: String?
    public var line: Line?
    public var location: Coordinate

    public var id: String { tripId }
}

struct RadarResponse: Decodable {
    var movements: [Movement]

    private enum CodingKeys: String, CodingKey { case movements }

    init(from decoder: Decoder) throws {
        if let c = try? decoder.container(keyedBy: CodingKeys.self),
           let list = try? c.decode([Movement].self, forKey: .movements) {
            movements = list
        } else {
            movements = try decoder.singleValueContainer().decode([Movement].self)
        }
    }
}

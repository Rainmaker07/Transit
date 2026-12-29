import Foundation

public enum NearestStop {
    /// How much further than the nearest stop a station may be and still be the one meant.
    static let stationReach = 800

    /// The station to show for where one stands: the nearest with trains, if it is within reach,
    /// else whatever stop is nearest.
    public static func choose(from stops: [Place]) -> Place? {
        let near = stops.filter(\.isStop).sorted { ($0.distance ?? .max) < ($1.distance ?? .max) }
        let station = near.first { stop in
            guard let products = stop.products, (stop.distance ?? .max) <= stationReach else { return false }
            return products.suburban || products.subway || products.regional || products.express
        }
        return station ?? near.first
    }
}

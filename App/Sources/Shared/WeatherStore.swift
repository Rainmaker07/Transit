import Foundation
import Observation
import TransitKit

/// Rain forecasts for walking hints, kept for a few minutes. The position is rounded to the
/// precision chosen in Settings before it leaves the phone.
@MainActor
@Observable
final class WeatherStore {
    static let enabledKey = "weatherHints"
    static let precisionKey = "weatherPrecision"

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var precision: LocationPrecision {
        LocationPrecision(rawValue: UserDefaults.standard.string(forKey: precisionKey) ?? "") ?? .default
    }

    private var cache: [String: Forecast] = [:]
    private let client = WeatherClient()

    /// The forecast for a place, or nil when hints are off or the service can't be reached.
    func forecast(near coordinate: Coordinate) async -> Forecast? {
        guard Self.enabled else { return nil }
        let precision = Self.precision
        let point = precision.apply(to: coordinate)
        let key = "\(precision.rawValue):\(String(format: "%.4f,%.4f", point.latitude, point.longitude))"
        if let cached = cache[key], Date.now.timeIntervalSince(cached.fetchedAt) < 600 { return cached }
        guard let fresh = try? await client.forecast(near: coordinate, precision: precision) else { return cache[key] }
        cache[key] = fresh
        return fresh
    }

    /// What the weather means for a walking leg that is still to come.
    func walkOutlook(for leg: Leg) async -> WalkRain? {
        guard leg.walking, let start = leg.departure ?? leg.plannedDeparture,
              let end = leg.arrival ?? leg.plannedArrival, end > .now,
              start < Date.now.addingTimeInterval(5 * 3600),
              let place = leg.origin.coordinate,
              let forecast = await forecast(near: place) else { return nil }
        return WalkRain.outlook(forecast, from: max(start, .now), to: max(end, start.addingTimeInterval(60)))
    }
}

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

    static let winterKey = "winterHints"
    static let winterStrengthKey = "winterStrength"

    /// Ice and snow hints, on top of the rain hints.
    static var winterEnabled: Bool {
        enabled && (UserDefaults.standard.object(forKey: winterKey) as? Bool ?? true)
    }

    /// How much slower to walk on ice and snow: none, light, normal or strong.
    static var winterStrength: Double {
        switch UserDefaults.standard.string(forKey: winterStrengthKey) ?? "normal" {
        case "off": return 0
        case "light": return 0.5
        case "strong": return 1.5
        default: return 1
        }
    }

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var precision: LocationPrecision {
        LocationPrecision(rawValue: UserDefaults.standard.string(forKey: precisionKey) ?? "") ?? .default
    }

    @ObservationIgnored private var cache: [String: Forecast] = [:]
    /// Forecasts being loaded, so that several cards asking at once share one request.
    @ObservationIgnored private var loading: [String: Task<Forecast?, Never>] = [:]
    @ObservationIgnored private var alertCache: [String: (fetched: Date, alerts: [WinterAlert])] = [:]
    private let client = WeatherClient()

    /// The forecast for a place, or nil when hints are off or the service can't be reached.
    func forecast(near coordinate: Coordinate) async -> Forecast? {
        guard Self.enabled else { return nil }
        let precision = Self.precision
        let point = precision.apply(to: coordinate)
        let key = "\(precision.rawValue):\(String(format: "%.4f,%.4f", point.latitude, point.longitude))"
        if let cached = cache[key], Date.now.timeIntervalSince(cached.fetchedAt) < 600 { return cached }
        if let running = loading[key] { return await running.value ?? cache[key] }
        let load = Task { await self.load(near: coordinate, point: point, precision: precision) }
        loading[key] = load
        let fresh = await load.value
        loading[key] = nil
        if let fresh { cache[key] = fresh }
        return fresh ?? cache[key]
    }

    private func load(near coordinate: Coordinate, point: Coordinate, precision: LocationPrecision) async -> Forecast? {
        async let apple = WeatherKitSource.rain(near: point)
        var fresh = try? await client.forecast(near: coordinate, precision: precision)
        // Apple Weather's minute-by-minute rain replaces Open-Meteo's, which keeps the ground data
        // (soil temperature, snow depth) Apple doesn't give. Either one alone is enough.
        if let rain = await apple {
            let steps = Forecast.steps(fromMinutely: rain.minutes)
            fresh = (fresh ?? Forecast(steps: [])).replacingRain(steps: steps, temperature: rain.temperature)
        }
        return fresh
    }

    /// The German Weather Service's ice, snow and frost warnings for a place.
    func alerts(near coordinate: Coordinate) async -> [WinterAlert] {
        guard Self.winterEnabled else { return [] }
        let precision = Self.precision
        let point = precision.apply(to: coordinate)
        let key = "\(precision.rawValue):\(String(format: "%.4f,%.4f", point.latitude, point.longitude))"
        if let cached = alertCache[key], Date.now.timeIntervalSince(cached.fetched) < 900 { return cached.alerts }
        guard let fresh = try? await client.alerts(near: coordinate, precision: precision) else { return alertCache[key]?.alerts ?? [] }
        alertCache[key] = (.now, fresh)
        return fresh
    }

    /// What the ground is probably like at a place and time; nil when ice and snow hints are off.
    func groundAdvice(near coordinate: Coordinate, at time: Date) async -> GroundAdvice? {
        guard Self.winterEnabled, time < Date.now.addingTimeInterval(11 * 3600) else { return nil }
        let forecast = await self.forecast(near: coordinate) ?? Forecast(steps: [])
        let alerts = await self.alerts(near: coordinate)
        return forecast.groundAdvice(at: time, alerts: alerts, strength: Self.winterStrength)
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

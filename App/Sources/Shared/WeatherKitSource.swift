import CoreLocation
import Foundation
import TransitKit
import WeatherKit

/// Rain and temperature from Apple Weather. Needs the WeatherKit capability, which only a build
/// signed with a paid developer account has; without it every call fails and Flink keeps using
/// Open-Meteo, so this is always optional.
enum WeatherKitSource {
    static let key = "appleWeather"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Where the legal attribution Apple asks for lives.
    static let attributionURL = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    struct Rain {
        /// Rain rates minute by minute (millimetres per hour), for the next hour.
        var minutes: [(time: Date, mmPerHour: Double)]
        var temperature: Double?
    }

    /// The next hour's rain and the temperature now, or nil when Apple Weather can't be reached
    /// or isn't allowed for this build.
    static func rain(near coordinate: Coordinate) async -> Rain? {
        guard enabled else { return nil }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let (minute, current) = try? await WeatherService.shared.weather(for: location, including: .minute, .current)
        else { return nil }
        let samples = (minute?.forecast ?? []).map { item in
            // Metres per second to millimetres per hour.
            (time: item.date, mmPerHour: item.precipitationIntensity.converted(to: .metersPerSecond).value * 3_600_000)
        }
        return Rain(minutes: samples, temperature: current.temperature.converted(to: .celsius).value)
    }
}

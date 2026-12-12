import Foundation

/// How fast the user walks. Set from a preset, a number, or one walk they timed.
public struct WalkingSpeed: Codable, Hashable, Sendable {
    /// Metres per second.
    public var metersPerSecond: Double

    public static let range: ClosedRange<Double> = 2.0...8.0 // km/h
    public static let slow = WalkingSpeed(kmh: 3.6)
    public static let normal = WalkingSpeed(kmh: 4.8)
    public static let fast = WalkingSpeed(kmh: 6.0)

    public init(kmh: Double) {
        let clamped = min(max(kmh, Self.range.lowerBound), Self.range.upperBound)
        metersPerSecond = clamped / 3.6
    }

    /// From a walk that took `duration` seconds over `distance` metres. Nil for values that make no sense.
    public init?(distance: Double, duration: TimeInterval) {
        guard distance >= 50, duration >= 20 else { return nil }
        let kmh = distance / duration * 3.6
        guard Self.range.contains(kmh) else { return nil }
        self.init(kmh: kmh)
    }

    public var kmh: Double { metersPerSecond * 3.6 }

    /// How long a walk of `meters` takes, in seconds.
    public func duration(forMeters meters: Double) -> TimeInterval {
        meters / metersPerSecond
    }

    /// The nearest of the three speeds the timetable service understands, so that its own
    /// change times fit.
    public var apiPreset: String {
        if kmh < 4.2 { return "slow" }
        if kmh > 5.4 { return "fast" }
        return "normal"
    }

    /// "4.8 km/h".
    public var label: String { String(format: "%.1f km/h", kmh) }
}

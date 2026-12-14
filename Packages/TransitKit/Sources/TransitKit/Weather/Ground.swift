import Foundation

/// The weather at one hour, as far as the ground under your feet is concerned.
public struct GroundSample: Sendable, Equatable {
    public var time: Date
    public var airTemp: Double?
    /// Temperature at the surface, in °C.
    public var groundTemp: Double?
    /// Snow on the ground, in metres.
    public var snowDepth: Double?
    /// Snow falling, in cm per hour.
    public var snowfall: Double?
    /// Rain and snow melted, in mm per hour.
    public var precipitation: Double?
    /// WMO weather code.
    public var code: Int?

    public init(time: Date, airTemp: Double? = nil, groundTemp: Double? = nil, snowDepth: Double? = nil,
                snowfall: Double? = nil, precipitation: Double? = nil, code: Int? = nil) {
        self.time = time
        self.airTemp = airTemp
        self.groundTemp = groundTemp
        self.snowDepth = snowDepth
        self.snowfall = snowfall
        self.precipitation = precipitation
        self.code = code
    }
}

public enum GroundRisk: Int, Comparable, Sendable {
    case none, snow, possibleIce, ice
    public static func < (a: GroundRisk, b: GroundRisk) -> Bool { a.rawValue < b.rawValue }
}

/// A warning of the German Weather Service about ice, snow or frost.
public struct WinterAlert: Sendable, Equatable {
    public enum Kind: Sendable { case ice, snow, frost }
    public var kind: Kind
    public var headline: String
    public var onset: Date?
    public var expires: Date?

    public init(kind: Kind, headline: String, onset: Date? = nil, expires: Date? = nil) {
        self.kind = kind
        self.headline = headline
        self.onset = onset
        self.expires = expires
    }

    public func isActive(at time: Date) -> Bool {
        (onset.map { $0 <= time.addingTimeInterval(1800) } ?? true) && (expires.map { $0 > time } ?? true)
    }
}

public enum DWDAlerts {
    /// The ice, snow and frost warnings of a Bright Sky answer; others are left out.
    public static func parse(_ data: Data) -> [WinterAlert] {
        struct Root: Decodable {
            struct Alert: Decodable {
                var event_en: String?
                var event_de: String?
                var headline_en: String?
                var headline_de: String?
                var onset: String?
                var expires: String?
            }
            var alerts: [Alert]?
        }
        guard let root = try? JSONDecoder().decode(Root.self, from: data) else { return [] }
        return (root.alerts ?? []).compactMap { alert in
            let event = "\(alert.event_de ?? "") \(alert.event_en ?? "")".lowercased()
            let kind: WinterAlert.Kind
            if ["glatteis", "glätte", "black ice", "glaze", "slippery", "ice"].contains(where: event.contains) { kind = .ice }
            else if ["schnee", "snow"].contains(where: event.contains) { kind = .snow }
            else if event.contains("frost") { kind = .frost }
            else { return nil }
            let headline = alert.headline_en ?? alert.headline_de ?? alert.event_en ?? alert.event_de ?? "Weather warning"
            return WinterAlert(kind: kind, headline: headline, onset: date(alert.onset), expires: date(alert.expires))
        }
    }

    static func date(_ string: String?) -> Date? {
        guard let string else { return nil }
        let plain = ISO8601DateFormatter()
        if let d = plain.date(from: string) { return d }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: string)
    }
}

/// What the ground is probably like at a time and place, and what it does to walking.
public struct GroundAdvice: Equatable, Sendable {
    public var risk: GroundRisk
    public var snowCm: Int
    /// "Black ice possible", "Snow on the ground (4 cm)"; nil when there is nothing to say.
    public var message: String?
    /// The German Weather Service's own words, when it warns.
    public var warning: String?
    /// Walking takes this many times as long (1 = no change).
    public var slowdown: Double

    public static let clear = GroundAdvice(risk: .none, snowCm: 0, message: nil, warning: nil, slowdown: 1)

    /// "+3 min for ice" for a walk of `minutes`, nil when no extra time.
    public func extra(forWalkOf minutes: Int) -> (minutes: Int, reason: String)? {
        let more = Int((Double(minutes) * (slowdown - 1)).rounded())
        guard more >= 1 else { return nil }
        return (more, risk >= .possibleIce ? "ice" : "snow")
    }
}

extension Forecast {
    static let freezingCodes: Set<Int> = [56, 57, 66, 67]
    static let snowCodes: Set<Int> = [71, 73, 75, 77, 85, 86]

    /// A guess from temperatures, rain and snow, with the German Weather Service's warnings added.
    /// `strength` scales the slowdown: 0 none, 1 normal, 1.5 strong.
    public func groundAdvice(at time: Date, alerts: [WinterAlert] = [], strength: Double = 1) -> GroundAdvice {
        let activeAlerts = alerts.filter { $0.isActive(at: time) }
        var risk = GroundRisk.none
        var snowCm = 0
        var falling = false
        if let sample = ground.min(by: { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }),
           abs(sample.time.timeIntervalSince(time)) <= 2 * 3600 {
            let air = sample.airTemp ?? 10
            let surface = sample.groundTemp ?? air
            let code = sample.code ?? 0
            let rainNow = (sample.precipitation ?? 0) >= 0.1 && !Self.snowCodes.contains(code)
            // Wet within the last six hours: rain, or snow melting.
            let wetBefore = ground.contains { other in
                other.time <= sample.time && sample.time.timeIntervalSince(other.time) <= 6 * 3600
                    && ((other.precipitation ?? 0) >= 0.1 || Self.snowCodes.contains(other.code ?? 0))
            }
            if Self.freezingCodes.contains(code) || (rainNow && surface <= 0.5 && air <= 2) {
                risk = .ice
            } else if surface <= 0.5 && (wetBefore || (sample.snowDepth ?? 0) > 0.005) {
                risk = .possibleIce
            }
            snowCm = Int(((sample.snowDepth ?? 0) * 100).rounded())
            falling = (sample.snowfall ?? 0) >= 0.1
            if risk < .snow, snowCm >= 1 || falling { risk = .snow }
        }
        var warning: String?
        for alert in activeAlerts {
            switch alert.kind {
            case .ice:
                if risk < .possibleIce { risk = .possibleIce }
                warning = warning ?? alert.headline
            case .snow:
                if risk < .snow { risk = .snow }
                warning = warning ?? alert.headline
            case .frost:
                warning = warning ?? alert.headline
            }
        }
        let message: String?
        switch risk {
        case .ice: message = "Icy: take care"
        case .possibleIce: message = "Black ice possible"
        case .snow: message = snowCm >= 1 ? "Snow on the ground (\(snowCm) cm)" : "Snow falling"
        case .none: message = nil
        }
        var base = 1.0
        switch risk {
        case .ice: base = 1.25
        case .possibleIce: base = 1.12
        case .snow: base = 1 + Double(min(max(snowCm, 1), 10)) * 0.02 + (falling ? 0.05 : 0)
        case .none: base = 1
        }
        return GroundAdvice(risk: risk, snowCm: snowCm, message: message, warning: warning,
                            slowdown: 1 + (base - 1) * max(strength, 0))
    }
}

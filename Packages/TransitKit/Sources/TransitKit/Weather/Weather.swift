import Foundation

/// How exactly the position is given to the weather service.
public enum LocationPrecision: String, CaseIterable, Identifiable, Codable, Sendable {
    case exact, m250, km1

    public var id: String { rawValue }
    public static let `default`: LocationPrecision = .m250

    public var displayName: String {
        switch self {
        case .exact: return "Exact"
        case .m250: return "About 250 m"
        case .km1: return "About 1 km"
        }
    }

    /// Size of the grid cells the position is moved to the middle of; nil is no rounding.
    public var cell: Double? {
        switch self {
        case .exact: return nil
        case .m250: return 250
        case .km1: return 1000
        }
    }

    /// The middle of the grid cell the position lies in, so the service never learns more than that.
    public func apply(to c: Coordinate) -> Coordinate {
        guard let metres = cell else { return c }
        let dLat = metres / 111_320
        let lat = (c.latitude / dLat).rounded(.down) * dLat + dLat / 2
        // The width of a cell follows the cell's own latitude, so everyone in it gets the same point.
        let dLon = metres / (111_320 * max(cos(lat * .pi / 180), 0.01))
        return Coordinate(latitude: lat, longitude: (c.longitude / dLon).rounded(.down) * dLon + dLon / 2)
    }
}

/// Rain expected at one place, in steps of 15 minutes, from the weather service (Open-Meteo, which
/// carries the German Weather Service's nowcast for Germany).
public struct Forecast: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        /// The step covers the 15 minutes before this time.
        public var end: Date
        public var mm: Double
        public var start: Date { end.addingTimeInterval(-900) }
        /// Millimetres per hour at this step.
        public var rate: Double { mm * 4 }
    }

    public var steps: [Step]
    public var temperature: Double?
    public var fetchedAt: Date
    /// Hour by hour: air and ground temperature, snow, rain. For ice and snow on the way.
    public var ground: [GroundSample]

    public init(steps: [Step], temperature: Double? = nil, fetchedAt: Date = .now, ground: [GroundSample] = []) {
        self.steps = steps
        self.temperature = temperature
        self.fetchedAt = fetchedAt
        self.ground = ground
    }

    /// Below this a step counts as dry.
    public static let wet = 0.05

    public static func parse(_ data: Data, now: Date = .now) -> Forecast? {
        struct Answer: Decodable {
            struct Current: Decodable { var temperature_2m: Double? }
            struct Minutely: Decodable { var time: [Double]; var precipitation: [Double?] }
            struct Hourly: Decodable {
                var time: [Double]
                var temperature_2m: [Double?]?
                var soil_temperature_0cm: [Double?]?
                var snow_depth: [Double?]?
                var snowfall: [Double?]?
                var precipitation: [Double?]?
                var weather_code: [Int?]?
            }
            var current: Current?
            var minutely_15: Minutely?
            var hourly: Hourly?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let m = answer.minutely_15 else { return nil }
        var ground: [GroundSample] = []
        if let h = answer.hourly {
            func value<T>(_ array: [T?]?, _ i: Int) -> T? { array.flatMap { i < $0.count ? $0[i] : nil } }
            ground = h.time.enumerated().map { i, time in
                GroundSample(time: Date(timeIntervalSince1970: time), airTemp: value(h.temperature_2m, i),
                             groundTemp: value(h.soil_temperature_0cm, i), snowDepth: value(h.snow_depth, i),
                             snowfall: value(h.snowfall, i), precipitation: value(h.precipitation, i), code: value(h.weather_code, i))
            }
        }
        let steps = zip(m.time, m.precipitation).compactMap { time, mm in
            mm.map { Step(end: Date(timeIntervalSince1970: time), mm: $0) }
        }
        return Forecast(steps: steps, temperature: answer.current?.temperature_2m, fetchedAt: now, ground: ground)
    }

    /// The rain falling between two times, in millimetres, and the heaviest rate (mm/h) in that time.
    public func rain(from: Date, to: Date) -> (mm: Double, peak: Double) {
        var total = 0.0
        var peak = 0.0
        for step in steps {
            let overlap = min(step.end, to).timeIntervalSince(max(step.start, from))
            guard overlap > 0 else { continue }
            total += step.mm * overlap / 900
            if step.mm >= Self.wet { peak = max(peak, step.rate) }
        }
        return (total, peak)
    }

    /// Minutes between two times in which it rains.
    public func wetMinutes(from: Date, to: Date) -> Double {
        steps.reduce(0) { total, step in
            guard step.mm >= Self.wet else { return total }
            let overlap = min(step.end, to).timeIntervalSince(max(step.start, from))
            return total + max(0, overlap) / 60
        }
    }

    /// Whether it rains at `time`.
    public func isWet(at time: Date) -> Bool {
        steps.first { $0.start <= time && time < $0.end }.map { $0.mm >= Self.wet } ?? false
    }

    /// When the next rain starts after `time` (or `time` itself while it rains), within `horizon`.
    public func nextRain(after time: Date, within horizon: TimeInterval = 3600) -> Date? {
        if isWet(at: time) { return time }
        return steps.first { $0.start >= time && $0.start <= time.addingTimeInterval(horizon) && $0.mm >= Self.wet }?.start
    }

    /// When the rain stops, if it rains at `time`; nil if dry or if it doesn't stop within the forecast.
    public func rainStops(after time: Date) -> Date? {
        guard isWet(at: time) else { return nil }
        return steps.first { $0.start >= time && $0.mm < Self.wet }?.start
    }
}

/// What the weather means for walking between two times.
public enum WalkRain: Equatable, Sendable {
    case dry
    /// It rains while walking: how hard and how much falls.
    case during(intensity: String, mm: Double)
    /// Dry for the walk, but rain starts shortly after (minutes after the walk ends).
    case soonAfter(minutes: Int)

    public static func outlook(_ forecast: Forecast, from start: Date, to end: Date) -> WalkRain {
        let rain = forecast.rain(from: start, to: end)
        if rain.mm >= 0.1 {
            return .during(intensity: intensity(rate: rain.peak), mm: rain.mm)
        }
        if let next = forecast.nextRain(after: end, within: 1800) {
            return .soonAfter(minutes: max(1, Int(next.timeIntervalSince(end) / 60)))
        }
        return .dry
    }

    public static func intensity(rate: Double) -> String {
        rate < 2.5 ? "light rain" : rate < 7.6 ? "rain" : "heavy rain"
    }

    /// What to expect at the destination when you get there, nil for dry weather.
    public static func arrivalNote(_ forecast: Forecast, at arrival: Date, place: String) -> String? {
        if forecast.isWet(at: arrival) {
            let raw = intensity(rate: forecast.rain(from: arrival, to: arrival.addingTimeInterval(900)).peak)
            let kind = raw.prefix(1).uppercased() + raw.dropFirst()
            if let stops = forecast.rainStops(after: arrival) {
                return "\(kind) at \(place) when you arrive, easing about \(max(1, Int(stops.timeIntervalSince(arrival) / 60))) min later"
            }
            return "\(kind) at \(place) when you arrive"
        }
        if let start = forecast.nextRain(after: arrival, within: 1800) {
            return "Rain at \(place) about \(max(1, Int(start.timeIntervalSince(arrival) / 60))) min after you arrive"
        }
        return nil
    }

    /// A sentence for a walk, nil when there is nothing to say.
    public var message: String? {
        switch self {
        case .dry: return nil
        case .during(let intensity, _): return "Expect \(intensity) while you walk"
        case .soonAfter(let minutes): return "Dry for this walk, rain \(minutes) min after"
        }
    }
}

/// Reads the forecast from Open-Meteo. Free and without a key for non-commercial use.
public struct WeatherClient: Sendable {
    public var session: URLSession = .shared
    public static let baseURL = URL(string: "https://api.open-meteo.com/v1/forecast")!

    public init(session: URLSession = .shared) { self.session = session }

    public func forecast(near coordinate: Coordinate, precision: LocationPrecision) async throws -> Forecast {
        let point = precision.apply(to: coordinate)
        var components = URLComponents(url: Self.baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", point.latitude)),
            .init(name: "longitude", value: String(format: "%.4f", point.longitude)),
            .init(name: "minutely_15", value: "precipitation"),
            .init(name: "forecast_minutely_15", value: "24"),
            .init(name: "past_minutely_15", value: "2"),
            .init(name: "current", value: "temperature_2m"),
            .init(name: "hourly", value: "temperature_2m,soil_temperature_0cm,snow_depth,snowfall,precipitation,weather_code"),
            .init(name: "past_hours", value: "6"),
            .init(name: "forecast_hours", value: "12"),
            .init(name: "timeformat", value: "unixtime"),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        guard let forecast = Forecast.parse(data) else { throw URLError(.cannotParseResponse) }
        return forecast
    }
}

extension WeatherClient {
    public static let alertsURL = URL(string: "https://api.brightsky.dev/alerts")!

    /// The German Weather Service's warnings for a place (through Bright Sky, which is free and
    /// needs no key). Black ice, snow and frost warnings are kept.
    public func alerts(near coordinate: Coordinate, precision: LocationPrecision) async throws -> [WinterAlert] {
        let point = precision.apply(to: coordinate)
        var components = URLComponents(url: Self.alertsURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "lat", value: String(format: "%.4f", point.latitude)),
            .init(name: "lon", value: String(format: "%.4f", point.longitude)),
            .init(name: "tz", value: "Europe/Berlin"),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        return DWDAlerts.parse(data)
    }
}

extension Forecast {
    /// Quarter-hour steps from rates given minute by minute (millimetres per hour), as Apple's
    /// WeatherKit gives them. Each step takes the mean rate of the samples inside it.
    public static func steps(fromMinutely samples: [(time: Date, mmPerHour: Double)]) -> [Step] {
        var buckets: [Int: (sum: Double, count: Int)] = [:]
        for sample in samples {
            let index = Int((sample.time.timeIntervalSince1970 / 900).rounded(.down))
            let old = buckets[index] ?? (0, 0)
            buckets[index] = (old.sum + max(0, sample.mmPerHour), old.count + 1)
        }
        return buckets.keys.sorted().map { index in
            let bucket = buckets[index]!
            return Step(end: Date(timeIntervalSince1970: Double(index + 1) * 900), mm: bucket.sum / Double(bucket.count) / 4)
        }
    }

    /// The same forecast with rain and temperature from another source, keeping the ground data
    /// (soil temperature, snow depth) the other source doesn't have.
    public func replacingRain(steps newSteps: [Step], temperature newTemperature: Double?) -> Forecast {
        var copy = self
        if !newSteps.isEmpty { copy.steps = newSteps }
        if let newTemperature { copy.temperature = newTemperature }
        return copy
    }
}

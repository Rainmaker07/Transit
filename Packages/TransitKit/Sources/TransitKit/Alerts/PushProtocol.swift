import Foundation

/// What the app tells a Flink push server (see server/README.md). The server follows the journeys
/// with the timetable and sends a push notification when one is delayed or cancelled, so alerts
/// come on time even when the app isn't running. Needs a paid Apple developer account.
public enum PushProtocol {
    public static let version = 1

    /// The device, sent once and whenever its token changes.
    public struct Device: Codable, Hashable, Sendable {
        public var token: String
        /// "development" for builds installed from Xcode, "production" for TestFlight and the App Store.
        public var environment: String
        public var bundleId: String
        public var appVersion: String
        /// Lets the server start a Live Activity while the app isn't running (iOS 17.2 and later).
        public var startToken: String?

        public init(token: String, environment: String, bundleId: String, appVersion: String, startToken: String? = nil) {
            self.startToken = startToken
            self.token = token
            self.environment = environment
            self.bundleId = bundleId
            self.appVersion = appVersion
        }
    }

    /// One journey for the server to follow until it arrives.
    /// `refreshToken` may stand for a trip with stops (`StopTrips`), which only servers that say so can follow.
    public struct Watch: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable { case trip, commute }

        public var id: String
        public var token: String
        public var kind: Kind
        /// The timetable's refresh token of the journey.
        public var refreshToken: String
        public var title: String
        public var destination: String
        public var departure: Date?
        public var arrival: Date?
        /// Minutes of change in arrival or departure that are worth a notification.
        public var threshold: Int
        /// Sorts of news ("late", "cancelled", "missed") the user doesn't want to be told at all.
        public var never: [String]?
        /// Those not wanted while the Live Activity shows the trip.
        public var quiet: [String]?

        public init(id: String, token: String, kind: Kind, refreshToken: String, title: String, destination: String,
                    departure: Date?, arrival: Date?, threshold: Int = 3) {
            self.id = id
            self.token = token
            self.kind = kind
            self.refreshToken = refreshToken
            self.title = title
            self.destination = destination
            self.departure = departure
            self.arrival = arrival
            self.threshold = threshold
        }

        /// A watch for a journey, or nil when the journey can't be refreshed.
        public init?(journey: Journey, token: String, kind: Kind, title: String) {
            guard let refreshToken = journey.refreshToken else { return nil }
            // The server compares these with what the timetable says, which doesn't know the added walks.
            let known = journey.withoutAddedWalks
            self.init(id: Self.id(for: journey, kind: kind), token: token, kind: kind, refreshToken: refreshToken,
                      title: title, destination: journey.legs.last?.destination.name ?? "",
                      departure: known.departure, arrival: known.arrival)
        }

        /// Stable for the same journey, and short enough for a URL path.
        public static func id(for journey: Journey, kind: Kind) -> String { id(journeyId: journey.id, kind: kind) }

        public static func id(journeyId: String, kind: Kind) -> String {
            var hash: UInt64 = 14_695_981_039_346_656_037
            for byte in "\(kind.rawValue)|\(journeyId)".utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 1_099_511_628_211
            }
            return String(hash, radix: 16)
        }
    }

    /// The device token as the hex string servers expect.
    public static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// A server address the user typed, as a base URL: https only, except on the local network.
    public static func baseURL(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty
        else { return nil }
        let local = host == "localhost" || host.hasSuffix(".local") || host.hasPrefix("192.168.") || host.hasPrefix("10.")
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        return url
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// Why registering for push failed, in plain words.
    public static func explain(registrationError message: String) -> String {
        if message.localizedCaseInsensitiveContains("aps-environment") || message.localizedCaseInsensitiveContains("entitlement") {
            return "This install can't receive push notifications: it needs the Push Notifications capability, which only a paid Apple developer account can sign. Flink keeps using its own alerts until then."
        }
        if message.localizedCaseInsensitiveContains("simulator") {
            return "The simulator can't register for push notifications."
        }
        return "Couldn't register for push notifications: \(message)"
    }
}

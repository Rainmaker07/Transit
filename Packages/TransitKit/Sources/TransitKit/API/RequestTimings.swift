import Foundation

/// How long the latest timetable requests took: waiting for the service, and reading the answer
/// on the phone. Shown in Settings to tell a slow service from a slow app.
public final class RequestTimings: @unchecked Sendable {
    public struct Entry: Identifiable, Hashable, Sendable {
        public var id = UUID()
        public var date: Date
        /// "Connections", "Search", "Departures", …
        public var kind: String
        public var bytes: Int
        public var network: TimeInterval
        public var decoding: TimeInterval
        /// "BVG" or "VBB"; nil for another address.
        public var server: String?
    }

    public static let shared = RequestTimings()
    private let lock = NSLock()
    private var entries: [Entry] = []

    public func record(path: String, bytes: Int, network: TimeInterval, decoding: TimeInterval, server: String? = nil, at date: Date = .now) {
        let entry = Entry(date: date, kind: Self.kind(of: path), bytes: bytes, network: network, decoding: decoding, server: server)
        lock.lock()
        entries.insert(entry, at: 0)
        if entries.count > 40 { entries.removeLast(entries.count - 40) }
        lock.unlock()
    }

    public var latest: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    static func kind(of path: String) -> String {
        if path.hasPrefix("/journeys/") { return "Refresh connection" }
        if path.hasPrefix("/journeys") { return "Connections" }
        if path.hasPrefix("/locations/nearby") { return "Nearby stops" }
        if path.hasPrefix("/locations") { return "Search" }
        if path.contains("/departures") { return "Departures" }
        if path.hasPrefix("/trips") { return "Trip" }
        if path.hasPrefix("/radar") { return "Vehicles" }
        if path.hasPrefix("/stops") { return "Stop" }
        return path
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Keeps the last answer of route searches and departure boards on the device, so they still open
/// when there is no connection. The saved answer is only used when the request fails for lack of a
/// connection, never in place of fresh data.
public final class OfflineCache: @unchecked Sendable {
    public static let shared = OfflineCache()

    /// A saved answer older than this isn't shown in place of a failed request.
    public static let maxAge: TimeInterval = 2 * 3600

    private let directory: URL
    private let lock = NSLock()
    private var servedHandler: (@Sendable (Date?) -> Void)?

    public init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OfflineTimetable", isDirectory: true)
        self.directory = base
    }

    /// Called with the time a saved answer was stored when one is shown instead of fresh data, and
    /// with nil whenever fresh data arrives.
    public func onServed(_ handler: (@Sendable (Date?) -> Void)?) {
        lock.lock(); servedHandler = handler; lock.unlock()
    }

    func notify(_ date: Date?) {
        lock.lock(); let handler = servedHandler; lock.unlock()
        handler?(date)
    }

    /// Searches and boards are kept; refreshes of a followed trip and map data are not.
    static func isCacheable(path: String) -> Bool {
        path == "/journeys" || path.hasSuffix("/departures")
    }

    /// The failures that mean "no connection", as opposed to a bad answer from the service.
    static func isOffline(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
             .cannotFindHost, .dataNotAllowed, .internationalRoamingOff, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    public func store(_ data: Data, key: String, now: Date = .now) {
        let url = file(for: key)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        if Int.random(in: 0..<20) == 0 { prune() }
    }

    public func load(key: String) -> (data: Data, saved: Date)? {
        let url = file(for: key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let saved = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
        return (data, saved)
    }

    /// Keeps the newest 150 answers.
    func prune(keeping count: Int = 150) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]), files.count > count else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(count) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// A stable file name for a request URL (FNV-1a).
    static func name(for key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16) + ".json"
    }

    private func file(for key: String) -> URL { directory.appendingPathComponent(Self.name(for: key)) }
}

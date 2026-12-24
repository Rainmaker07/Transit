import Foundation

/// The two free timetable servers that answer for Berlin, and which of them to ask.
/// "Automatic" asks the one that has been quicker lately and falls back to the other when it fails.
public final class TimetableServers: @unchecked Sendable {
    public enum Choice: String, CaseIterable, Identifiable, Sendable {
        case automatic, bvg, vbb
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .automatic: return "Automatic"
            case .bvg: return "BVG"
            case .vbb: return "VBB"
            }
        }
    }

    public struct Stat: Sendable, Equatable {
        /// Moving average of the waiting time of successful requests, in seconds.
        public var average: TimeInterval?
        public var samples = 0
        public var lastSample: Date?
        /// Set by a failure and cleared by the next answer.
        public var failedAt: Date?
    }

    public static let bvg = BVGClient.defaultBaseURL
    public static let vbb = URL(string: "https://v6.vbb.transport.rest")!
    public static let defaultsKey = "timetableServer"
    public static let shared = TimetableServers()

    /// A server that failed is asked quietly in the background again after this long.
    static let penalty: TimeInterval = 5 * 60
    /// The slower server is tried again after this long, in case it has recovered.
    static let recheck: TimeInterval = 10 * 60

    private let lock = NSLock()
    private var stats: [URL: Stat] = [:]

    public init() {}

    public static func name(of url: URL) -> String { url == vbb ? "VBB" : "BVG" }

    public var choice: Choice {
        get { Choice(rawValue: UserDefaults.standard.string(forKey: Self.defaultsKey) ?? "") ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.defaultsKey) }
    }

    public func stat(for url: URL) -> Stat {
        lock.lock(); defer { lock.unlock() }
        return stats[url] ?? Stat()
    }

    public func record(_ url: URL, seconds: TimeInterval, at date: Date = .now) {
        lock.lock(); defer { lock.unlock() }
        var stat = stats[url] ?? Stat()
        stat.average = stat.average.map { $0 * 0.7 + seconds * 0.3 } ?? seconds
        stat.samples += 1
        stat.lastSample = date
        stat.failedAt = nil
        stats[url] = stat
    }

    public func recordFailure(_ url: URL, at date: Date = .now) {
        lock.lock(); defer { lock.unlock() }
        var stat = stats[url] ?? Stat()
        stat.failedAt = date
        stats[url] = stat
    }

    /// The slower server, when automatic mode hasn't heard from it for a while. It is asked quietly in the
    /// background then, never in place of a search the user is waiting for.
    public func serverToProbe(now: Date = .now) -> URL? {
        guard choice == .automatic else { return nil }
        lock.lock(); defer { lock.unlock() }
        let a = stats[Self.bvg] ?? Stat(), b = stats[Self.vbb] ?? Stat()
        let slow: URL
        // One that failed goes last until it answers again, so it has to be asked here to get back in front.
        if (a.failedAt == nil) != (b.failedAt == nil) {
            let failed = a.failedAt != nil ? Self.bvg : Self.vbb
            var stat = stats[failed] ?? Stat()
            guard let at = stat.failedAt, now.timeIntervalSince(at) >= Self.penalty else { return nil }
            stat.failedAt = now
            stats[failed] = stat
            return failed
        }
        switch (a.average, b.average) {
        case (nil, nil): return nil
        case (nil, _): slow = Self.bvg
        case (_, nil): slow = Self.vbb
        case let (x?, y?): slow = x <= y ? Self.vbb : Self.bvg
        }
        if let last = stats[slow]?.lastSample, now.timeIntervalSince(last) < Self.recheck { return nil }
        // Counted as asked now, so one probe at a time.
        var stat = stats[slow] ?? Stat()
        stat.lastSample = now
        stats[slow] = stat
        return slow
    }

    /// The servers to try, in order. One entry unless the choice is automatic.
    public func order(for choice: Choice? = nil, now: Date = .now) -> [URL] {
        switch choice ?? self.choice {
        case .bvg: return [Self.bvg]
        case .vbb: return [Self.vbb]
        case .automatic:
            let a = stat(for: Self.bvg), b = stat(for: Self.vbb)
            // A server that failed stays second until it has answered again (serverToProbe asks it on the side),
            // or a search would wait for it in vain every few minutes while it is down.
            switch (a.failedAt, b.failedAt) {
            case (.some, nil): return [Self.vbb, Self.bvg]
            case (nil, .some): return [Self.bvg, Self.vbb]
            default: break
            }
            // A server never asked yet is tried quietly in the background (serverToProbe), not by a search
            // the user is waiting for.
            if a.average == nil || b.average == nil { return b.average == nil ? [Self.bvg, Self.vbb] : [Self.vbb, Self.bvg] }
            let (fast, slow) = a.average! <= b.average! ? (Self.bvg, Self.vbb) : (Self.vbb, Self.bvg)
            return [fast, slow]
        }
    }

    /// The phone itself has no connection, so no server can be reached.
    static func isPhoneOffline(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(error.code)
    }

    /// Whether the error is the server's doing: it is down, overloaded or silent. Not an id it doesn't
    /// know, a search without a result, or a phone without a connection.
    static func isServerFault(_ error: Error) -> Bool {
        if let error = error as? URLError {
            return [.timedOut, .cannotConnectToHost, .cannotFindHost, .badServerResponse, .secureConnectionFailed].contains(error.code)
        }
        guard case let BVGError.http(status, message) = error else { return false }
        if let message, BVGError.explain(message) != nil { return false }
        return status >= 500 || status == 429
    }

    /// Whether the other server should be asked after this error.
    static func shouldFailOver(after error: Error, path: String) -> Bool {
        if error is CancellationError { return false }
        if let url = error as? URLError { return url.code != .cancelled }
        if case let BVGError.http(status, _) = error {
            // A connection refresh or trip id belongs to one server: the other may know it, or says so quickly.
            if path.hasPrefix("/journeys/") || path.hasPrefix("/trips") { return true }
            // The two servers don't know all of the same stop ids either.
            return status >= 500 || status == 429 || (error as? BVGError)?.isUnknownStop == true
        }
        return false
    }
}

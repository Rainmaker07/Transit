import Foundation

/// Remembers the results of a text conversion. Station names are compared thousands of times over
/// for the same few names, and each conversion takes several passes over the text.
final class TextCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private let limit: Int

    init(limit: Int = 20_000) { self.limit = limit }

    func value(for text: String, make: (String) -> String) -> String {
        lock.lock()
        let hit = values[text]
        lock.unlock()
        if let hit { return hit }
        let made = make(text)
        lock.lock()
        // Far more names than Berlin has stops: start over rather than grow without end.
        if values.count >= limit { values.removeAll(keepingCapacity: true) }
        values[text] = made
        lock.unlock()
        return made
    }
}

import Foundation

/// Orders place search results: places the user goes to often first, then stops nearby, then the
/// rest in the order the server found them. Known places can be shown before the server answers.
public enum PlaceRanking {
    /// How near a stop must be to count as nearby, in metres.
    public static let nearbyRadius: Double = 1500

    /// Whether every word typed starts a word of the name, ignoring case, accents and prefixes
    /// such as "S+U". "pots pl" matches "S+U Potsdamer Platz", "alex" matches "S+U Alexanderplatz".
    public static func matches(_ place: Place, query: String) -> Bool {
        let tokens = words(query)
        guard !tokens.isEmpty else { return false }
        let nameWords = words(place.name)
        return tokens.allSatisfy { token in nameWords.contains { $0.hasPrefix(token) } }
    }

    /// Merges what the server found with places the user knows.
    /// - Parameters:
    ///   - remote: the server's results, best first.
    ///   - known: places the user used before (recent, searched, taken trips), each counted once.
    ///   - usage: how often each place was used, by `usageKey`.
    ///   - nearby: stops around the user.
    ///   - location: where the user is, to find nearby places among the server's results too.
    public static func rank(
        query: String,
        remote: [Place],
        known: [Place] = [],
        usage: [String: Int] = [:],
        nearby: [Place] = [],
        location: Coordinate? = nil,
        limit: Int = 15
    ) -> [Place] {
        // The server's copy of a place carries its lines; prefer it to a stored one.
        var byKey: [String: Place] = [:]
        var order: [String] = []
        func add(_ place: Place, preferring: Bool) {
            let key = usageKey(place)
            if let existing = byKey[key] {
                if preferring || (existing.lines == nil && place.lines != nil) {
                    var merged = place
                    merged.distance = merged.distance ?? existing.distance
                    byKey[key] = merged
                }
            } else {
                byKey[key] = place
                order.append(key)
            }
        }
        for place in remote { add(place, preferring: true) }
        // A stop stored long ago can carry an id the timetable no longer works with. When the server has a
        // stop of that name at that spot, only the server's is offered, and what was used counts for it.
        var usage = usage
        for place in known + nearby where matches(place, query: query) {
            if let current = replacement(for: place, in: remote) {
                usage[usageKey(current), default: 0] += usage.removeValue(forKey: usageKey(place)) ?? 0
            } else {
                add(place, preferring: false)
            }
        }

        func distance(_ place: Place) -> Double? {
            if let location, let coordinate = place.coordinate { return location.distance(to: coordinate) }
            return place.distance.map(Double.init)
        }

        let remoteKeys = Set(remote.map(usageKey))
        let ranked = order.enumerated().map { index, key -> (place: Place, tier: Int, score: Double, index: Int) in
            let place = byKey[key]!
            let used = usage[key] ?? 0
            if used > 0 { return (place, 0, -Double(used), index) }
            if let d = distance(place), d <= nearbyRadius { return (place, 1, d, index) }
            // A server result the user's typing doesn't quite match (fuzzy) goes after the ones it does.
            let tier = remoteKeys.contains(key) && !matches(place, query: query) ? 3 : 2
            return (place, tier, 0, index)
        }
        .sorted { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.score != b.score { return a.score < b.score }
            return a.index < b.index
        }
        return Array(ranked.prefix(limit).map(\.place))
    }

    /// The server's stop meant by a stored one that has another id: same name, same spot.
    static func replacement(for stored: Place, in remote: [Place]) -> Place? {
        guard stored.isStop, !remote.contains(where: { usageKey($0) == usageKey(stored) }) else { return nil }
        return remote.first { stop in
            guard stop.isStop, words(stop.name) == words(stored.name),
                  let a = stored.coordinate, let b = stop.coordinate else { return false }
            return a.distance(to: b) < 300
        }
    }

    /// One key per place: the HAFAS stop id, or the name for addresses.
    public static func usageKey(_ place: Place) -> String {
        if place.isStop { return "stop:" + StopID.normalize(place.id) }
        return "name:" + words(place.name).joined(separator: " ")
    }

    /// The name's words, lower-cased and without accents.
    static func words(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .replacingOccurrences(of: "ß", with: "ss")
        return folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Lines in the order of the network: S-Bahn, U-Bahn, tram, bus, then the rest, each by number.
    public static func sortedLines(_ lines: [Line]) -> [Line] {
        let rank: [Product: Int] = [.suburban: 0, .subway: 1, .tram: 2, .bus: 3, .regional: 4, .express: 5, .ferry: 6]
        var seen = Set<String>()
        return lines
            .filter { seen.insert($0.name).inserted }
            .sorted { a, b in
                let ra = a.product.flatMap { rank[$0] } ?? 9, rb = b.product.flatMap { rank[$0] } ?? 9
                if ra != rb { return ra < rb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }
}

import Foundation
import TransitKit

/// Stops saved long ago can carry an id the timetable no longer works with, so that a search from them
/// never gets an answer. Each saved stop is looked up by name now and then, and swapped for the
/// timetable's where the id has changed.
@MainActor
enum StaleStops {
    private static let key = "checkedStops"
    private static let again: TimeInterval = 30 * 86_400
    private static var isRunning = false

    static func repair(saved: SavedPlaces, recents: RecentPlaces, history: TripHistory, commute: CommuteStore, client: BVGClient) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        var places = [saved.home, saved.work].compactMap { $0 } + saved.favourites + recents.places
        places += commute.plans.flatMap { [$0.from, $0.to] + [$0.preferences.via].compactMap { $0 } }
        places += history.entries.reversed().flatMap { [$0.from, $0.to] }

        var checked = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        var seen = Set<String>()
        let due = places.filter { $0.isStop && seen.insert($0.id).inserted && now - (checked[$0.id] ?? 0) > again }

        var fixes: [String: Place] = [:]
        // A few at a time: the timetable service is free and shared.
        for place in due.prefix(20) {
            do {
                if var current = try await client.currentVersion(of: place) {
                    current.distance = nil
                    current.lines = current.lines ?? place.lines
                    fixes[place.id] = current
                } else {
                    checked[place.id] = now
                }
            } catch {
                // No answer: asked again another time.
                break
            }
        }
        UserDefaults.standard.set(checked, forKey: key)
        guard !fixes.isEmpty else { return }
        saved.replace(fixes)
        recents.replace(fixes)
        history.replace(fixes)
        commute.replace(fixes)
    }
}

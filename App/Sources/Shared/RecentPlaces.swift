import Foundation
import Observation
import TransitKit

/// Recently used stops and addresses, most recent first.
@MainActor
@Observable
final class RecentPlaces {
    private(set) var places: [Place] = []
    private let key = "recentPlaces"
    private let limit = 12

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Place].self, from: data) {
            places = decoded
        }
    }

    func add(_ place: Place) {
        guard place.id != "current-location" else { return }
        var place = place
        // Places from boards and the map come without their lines; keep the ones already known.
        if place.lines == nil, let known = places.first(where: { $0.id == place.id })?.lines {
            place.lines = known
        }
        places.removeAll { $0.id == place.id }
        places.insert(place, at: 0)
        if places.count > limit { places.removeLast(places.count - limit) }
        persist()
    }

    /// Swaps stops for their current versions, by the old id.
    func replace(_ fixes: [String: Place]) {
        var seen = Set<String>()
        let updated = places.map { fixes[$0.id] ?? $0 }.filter { seen.insert($0.id).inserted }
        guard updated != places else { return }
        places = updated
        persist()
    }

    /// Loads the lines of recent stops that were saved without them, and keeps them.
    func fillMissingLines(client: BVGClient) async {
        let missing = places.filter { $0.isStop && ($0.lines ?? []).isEmpty }
        guard !missing.isEmpty else { return }
        var changed = false
        // The app's own data knows almost every stop; only the rest is asked for.
        let known = await Task.detached(priority: .utility) { missing.map { LocalStopLines.bundled.lines(for: $0) } }.value
        for (place, lines) in zip(missing, known) {
            if let lines, !lines.isEmpty {
                guard let index = places.firstIndex(where: { $0.id == place.id }) else { continue }
                places[index].lines = lines
                changed = true
                continue
            }
            guard let fresh = try? await client.stop(id: place.id), let lines = fresh.lines, !lines.isEmpty,
                  let index = places.firstIndex(where: { $0.id == place.id }) else { continue }
            places[index].lines = lines
            if places[index].products == nil { places[index].products = fresh.products }
            changed = true
        }
        if changed { persist() }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    var stops: [Place] { places.filter(\.isStop) }
}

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
        places.removeAll { $0.id == place.id }
        places.insert(place, at: 0)
        if places.count > limit { places.removeLast(places.count - limit) }
        if let data = try? JSONEncoder().encode(places) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    var stops: [Place] { places.filter(\.isStop) }
}

import Foundation
import Observation
import TransitKit

extension SearchSettings {
    /// As set by the user, for connections the app looks up by itself: the options that describe the
    /// traveller (step-free, time to change) count, those of one search (via, modes) don't.
    static var saved: SearchSettings {
        let defaults = UserDefaults.standard
        return SearchSettings(speed: WalkingStore.savedSpeed, maxWalkToStop: WalkingStore.savedMaxWalk,
                              vbbOnly: defaults.object(forKey: "vbbOnly") as? Bool ?? true,
                              preferences: RouteOptions.load(defaults.data(forKey: RouteOptions.key) ?? Data()).everyday)
    }
}

/// How fast the user walks, kept between launches.
@MainActor
@Observable
final class WalkingStore {
    var speed: WalkingSpeed {
        didSet {
            if let data = try? JSONEncoder().encode(speed) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }

    private static let key = "walkingSpeed"

    /// How far the user will walk to the first stop, or from the last, when an address has no stop
    /// close by. In metres.
    var maxWalkToStop: Int {
        didSet { UserDefaults.standard.set(maxWalkToStop, forKey: Self.maxWalkKey) }
    }

    static let maxWalkKey = "maxWalkToStop"
    static let maxWalkChoices = [500, 1000, 2000, 3000]

    nonisolated static var savedMaxWalk: Int {
        let value = UserDefaults.standard.integer(forKey: "maxWalkToStop")
        return value > 0 ? value : 2000
    }

    /// "500 m", "1 km".
    static func label(metres: Int) -> String {
        metres >= 1000 ? (metres % 1000 == 0 ? "\(metres / 1000) km" : String(format: "%.1f km", Double(metres) / 1000)) : "\(metres) m"
    }

    /// The saved speed, for work done outside the views (background checks).
    nonisolated static var savedSpeed: WalkingSpeed {
        UserDefaults.standard.data(forKey: "walkingSpeed").flatMap { try? JSONDecoder().decode(WalkingSpeed.self, from: $0) } ?? .normal
    }

    /// Reads the saved values again, after iCloud changed them.
    func reload() {
        let walk = Self.savedMaxWalk
        if walk != maxWalkToStop { maxWalkToStop = walk }
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(WalkingSpeed.self, from: data), saved != speed {
            speed = saved
        }
    }

    init() {
        maxWalkToStop = Self.savedMaxWalk
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(WalkingSpeed.self, from: data) {
            speed = saved
        } else {
            speed = .normal
        }
    }

    /// Minutes a walk of `meters` takes at this speed, at least one.
    func minutes(forMeters meters: Int) -> Int {
        max(1, Int((speed.duration(forMeters: Double(meters)) / 60).rounded()))
    }
}

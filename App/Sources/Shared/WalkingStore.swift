import Foundation
import Observation
import TransitKit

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

    /// The saved speed, for work done outside the views (background checks).
    nonisolated static var savedSpeed: WalkingSpeed {
        UserDefaults.standard.data(forKey: "walkingSpeed").flatMap { try? JSONDecoder().decode(WalkingSpeed.self, from: $0) } ?? .normal
    }

    init() {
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

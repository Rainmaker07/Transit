import Foundation

/// Which notifications about a followed trip the user wants, one choice for each sort.
public struct AlertPreferences: Hashable, Sendable {
    public enum Sort: String, CaseIterable, Hashable, Sendable {
        case leave, getOff, delays, changes

        /// Where the choice is kept.
        public var key: String { "tripAlert.\(rawValue)" }
        public var title: String {
            switch self {
            case .leave: return "Time to leave"
            case .getOff: return "Time to get off"
            case .delays: return "Delays"
            case .changes: return "Cancellations and missed changes"
            }
        }
    }

    public enum Mode: String, CaseIterable, Hashable, Sendable {
        case always
        /// Only while the trip isn't on the lock screen: it shows the same there.
        case withoutActivity
        case never

        public var title: String {
            switch self {
            case .always: return "Always"
            case .withoutActivity: return "Without Live Activity"
            case .never: return "Never"
            }
        }
    }

    public var modes: [Sort: Mode]

    public init(modes: [Sort: Mode] = [:]) {
        self.modes = modes
    }

    public static func saved(in defaults: UserDefaults = .standard) -> AlertPreferences {
        AlertPreferences(modes: Dictionary(uniqueKeysWithValues: Sort.allCases.compactMap { sort in
            defaults.string(forKey: sort.key).flatMap(Mode.init).map { (sort, $0) }
        }))
    }

    public func mode(_ sort: Sort) -> Mode { modes[sort] ?? .withoutActivity }

    /// - Parameter activityShowing: whether the trip is on the lock screen right now.
    public func allows(_ kind: TripAlert.Kind, activityShowing: Bool) -> Bool {
        guard let sort = Self.sort(of: kind) else { return true }
        switch mode(sort) {
        case .always: return true
        case .withoutActivity: return !activityShowing
        case .never: return false
        }
    }

    /// What a push server is told not to send at all, and not while the Live Activity is up.
    public var muted: (never: [String], withActivity: [String]) {
        (muted(.never), muted(.withoutActivity))
    }

    private func muted(_ mode: Mode) -> [String] {
        // The kinds a server tells about.
        [TripAlert.Kind.late, .cancelled, .missed]
            .filter { kind in Self.sort(of: kind).map { self.mode($0) == mode } ?? false }
            .map(\.rawValue)
    }

    /// The last train home has a switch of its own.
    static func sort(of kind: TripAlert.Kind) -> Sort? {
        switch kind {
        case .leave: return .leave
        case .getOff: return .getOff
        case .late: return .delays
        case .cancelled, .missed: return .changes
        case .lastTrain: return nil
        }
    }
}

import Foundation

/// How the user travels, for every connection the app looks up by itself or on request: Today, the last
/// train, the widgets, the watch, the commute and the Routes tab all ask the timetable the same way.
public struct SearchSettings: Codable, Hashable, Sendable {
    public var speed: WalkingSpeed
    /// How far to walk to a stop from an address without one close by, in metres.
    public var maxWalkToStop: Int
    /// Leaves out ICE, IC and other trains a VBB ticket isn't valid on.
    public var vbbOnly: Bool
    /// Step-free, time to change and the like.
    public var preferences: ConnectionPreferences

    public init(speed: WalkingSpeed = .normal, maxWalkToStop: Int = 2000, vbbOnly: Bool = true,
                preferences: ConnectionPreferences = ConnectionPreferences()) {
        self.speed = speed
        self.maxWalkToStop = maxWalkToStop
        self.vbbOnly = vbbOnly
        self.preferences = preferences
    }

    public func with(_ preferences: ConnectionPreferences) -> SearchSettings {
        var copy = self
        copy.preferences = preferences
        return copy
    }
}

extension BVGClient {
    public func journeys(from origin: Place, to destination: Place, time: TimeReference? = nil, page: Page? = nil,
                         results: Int = 5, settings: SearchSettings, remarks: Bool = false, tickets: Bool = false,
                         polylines: Bool = false) async throws -> JourneysResponse {
        try await journeys(from: origin, to: destination, time: time, page: page, results: results,
                           excluding: settings.vbbOnly ? [.express] : [], walkingSpeed: settings.speed,
                           preferences: settings.preferences, remarks: remarks, tickets: tickets,
                           maxWalkToStop: settings.maxWalkToStop, polylines: polylines)
    }
}

extension Sequence where Element == Journey {
    /// The first one to take: not cancelled and with changes that work, else at least not cancelled.
    /// nil when every one of them is cancelled.
    public var firstThatRuns: Journey? {
        let running = filter { !$0.legs.contains(where: \.cancelled) }
        return running.first { MissedChange.all(in: $0).isEmpty } ?? running.first
    }
}

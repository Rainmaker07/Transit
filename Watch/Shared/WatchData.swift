import Foundation
import TransitKit

/// What the watch app and its widgets both read, in the watch's own App Group container.
enum WatchData {
    /// A followed trip and who sends its notifications.
    struct Followed: Codable, Hashable {
        var trip: WatchState.Trip
        /// The iPhone follows it too. A trip only the watch knows stays when the phone has none.
        var byPhone: Bool
    }

    private static let stateKey = "watchState"
    private static let followedKey = "watchFollowed"

    static var state: WatchState {
        get { read(stateKey) ?? WatchState() }
        set { write(newValue, stateKey) }
    }

    static var followed: Followed? {
        get { read(followedKey).flatMap { (item: Followed) in item.trip.isOver() ? nil : item } }
        set { write(newValue, followedKey) }
    }

    private static func read<T: Decodable>(_ key: String) -> T? {
        AppGroup.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func write<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            AppGroup.defaults.set(data, forKey: key)
        } else {
            AppGroup.defaults.removeObject(forKey: key)
        }
    }

    /// The connections for the trip to show next.
    static func connections(from: Place, to: Place, upcoming: WatchState.Upcoming?, state: WatchState,
                            client: BVGClient = BVGClient(), results: Int = 5) async throws -> [Journey] {
        // A commute trip is looked up for its time once that is more than a moment away.
        var time: BVGClient.TimeReference?
        if let upcoming, upcoming.due > .now {
            time = upcoming.timing == .arriveBy ? .arrival(upcoming.due) : .departure(upcoming.due.addingTimeInterval(-5 * 60))
        }
        return try await client.journeys(from: from, to: to, time: time, results: results,
                                         excluding: state.vbbOnly ? [.express] : [], walkingSpeed: state.speed,
                                         preferences: upcoming?.plan.preferences, maxWalkToStop: state.maxWalkToStop,
                                         polylines: false).journeys
    }
}

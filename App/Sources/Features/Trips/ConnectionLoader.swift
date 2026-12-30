import Foundation
import Observation
import TransitKit

/// The connection behind the connection screen: its current times, drawn routes, and the boards at its stops.
@MainActor
@Observable
final class ConnectionLoader {
    private(set) var journey: Journey {
        didSet { version += 1 }
    }
    /// Counts the changes of `journey`, so that what is worked out from it is kept until the next one
    /// without comparing thousands of points on the map.
    private(set) var version = 0
    private(set) var updated: Date?
    private(set) var error: String?
    /// While the user pulls down, not while it updates by itself.
    private(set) var isRefreshing = false
    /// Departure boards of the rides' first stops, by leg index, for frequencies the journey lacks.
    private(set) var boards: [Int: [Departure]] = [:]

    init(_ journey: Journey) { self.journey = journey }

    /// How often an open connection looks for new times.
    static let interval: Double = 45

    /// Whether there is anything left to update.
    private var isOver: Bool { (journey.arrival ?? .distantPast) < .now.addingTimeInterval(-LiveActivitySweep.tripGrace) }

    func pull(client: BVGClient) async {
        isRefreshing = true
        defer { isRefreshing = false }
        #if DEBUG
        // Long enough for a screenshot of the page while it refreshes.
        if ProcessInfo.processInfo.arguments.contains("-slowRefresh") { try? await Task.sleep(for: .seconds(14)) }
        #endif
        await refresh(client: client, quietly: false)
        await loadBoards(client: client)
    }

    /// Keeps the times current for as long as the screen is open.
    func keepCurrent(client: BVGClient, liveTrip: LiveTripStore, speed: @MainActor () -> WalkingSpeed) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.interval))
            guard !Task.isCancelled else { return }
            if isRefreshing || isOver { continue }
            if liveTrip.isLive(journey) {
                // One look-up for the alerts, the lock screen and this page.
                await liveTrip.refreshIfStale(client: client, speed: speed())
                take(from: liveTrip)
            } else {
                await refresh(client: client, quietly: true)
            }
        }
    }

    /// Takes over the times of the trip being followed, when it is this one.
    func take(from liveTrip: LiveTripStore) {
        guard liveTrip.isLive(journey), let fresh = liveTrip.journey, let at = liveTrip.updated, at > updated ?? .distantPast else { return }
        show(fresh)
        updated = at
        error = nil
    }

    private func refresh(client: BVGClient, quietly: Bool) async {
        guard let token = journey.refreshToken else {
            if !quietly { error = "This connection can't be refreshed." }
            return
        }
        do {
            show(try await client.refreshJourney(token: token, keeping: journey.addedWalks, remarks: true, tickets: true,
                                                    known: journey))
            updated = .now
            error = nil
        } catch is CancellationError {
        } catch let failure as URLError where failure.code == .cancelled {
        } catch {
            if !quietly { self.error = "Couldn't refresh: \(error.localizedDescription)" }
        }
    }

    private func show(_ fresh: Journey) {
        var fresh = fresh
        if fresh.tickets?.isEmpty ?? true { fresh.tickets = journey.tickets }
        if fresh != journey { journey = fresh }
    }

    /// The connection list is fetched without the drawn route of each ride, to keep the search quick.
    /// They are filled in here, quietly: until then the map draws straight lines between the stops.
    func loadShapes(client: BVGClient) async {
        guard journey.legs.contains(where: { $0.isTransit && ($0.polyline?.count ?? 0) < 2 }),
              let token = journey.refreshToken,
              let fresh = try? await client.refreshJourney(token: token, known: journey) else { return }
        let freshRides = fresh.legs.filter(\.isTransit)
        // As they are now: the connection may have been refreshed meanwhile.
        var drawn = journey
        let rides = drawn.legs.indices.filter { drawn.legs[$0].isTransit }
        // Only the shapes are taken over, ride by ride; walks added by the planner stay as they are.
        guard freshRides.count == rides.count, !Task.isCancelled else { return }
        for (index, ride) in zip(rides, freshRides) where (drawn.legs[index].polyline?.count ?? 0) < 2 {
            guard ride.line?.name == drawn.legs[index].line?.name, let shape = ride.polyline else { continue }
            drawn.legs[index].polyline = shape
        }
        if drawn != journey { journey = drawn }
    }

    /// Fetches the departure board at the start of each ride whose frequency or next run is unknown.
    func loadBoards(client: BVGClient) async {
        await withTaskGroup(of: (Int, [Departure])?.self) { group in
            for (index, leg) in journey.legs.enumerated() where leg.isTransit {
                let known = LegService.of(leg)
                guard known.minInterval == nil || known.next == nil,
                      let start = leg.plannedDeparture ?? leg.departure else { continue }
                group.addTask {
                    guard let departures = try? await client.departures(
                        stopId: leg.origin.id, when: start.addingTimeInterval(-20 * 60), duration: 90
                    ) else { return nil }
                    return (index, departures)
                }
            }
            for await result in group {
                if let result { boards[result.0] = result.1 }
            }
        }
    }
}

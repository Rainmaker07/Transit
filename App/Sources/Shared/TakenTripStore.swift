import Foundation
import Observation
import TransitKit

/// The connections the user checked off as taken, newest first.
@MainActor
@Observable
final class TakenTripStore {
    private(set) var trips: [TakenTrip] = [] { didSet { revision &+= 1 } }
    /// Changes whenever `trips` does, to know when derived numbers must be worked out again.
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private var memo: [String: (revision: Int, value: Any)] = [:]
    var saveError: String?

    private let fileURL: URL = {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return directory.appendingPathComponent("taken_trips.json")
    }()

    /// The store the app uses, so a followed trip can update its delays.
    static weak var shared: TakenTripStore?

    init() {
        defer { Self.shared = self }
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([TakenTrip].self, from: data) {
            trips = decoded.sorted { $0.departure > $1.departure }
        }
        Task { await resolveCurrentLocations() }
    }

    /// Replaces "Current Location" in every trip by the street address there, or for trips from
    /// before the position was kept, by "Near" the stop next to it.
    func resolveCurrentLocations() async {
        var changed = false
        for id in trips.map(\.id) {
            guard var updated = self.trip(id: id) else { continue }
            for end in updated.currentLocationEnds {
                var name: String?
                if let point = end.point { name = await AddressLookup.address(for: point) }
                if name == nil, end.point == nil { name = updated.nearbyStopName(leg: end.leg, isStart: end.isStart) }
                guard let name else { continue }
                updated.rename(leg: end.leg, isStart: end.isStart, to: name)
                changed = true
            }
            if let index = trips.firstIndex(where: { $0.id == id }) { trips[index] = updated }
        }
        if changed { persist() }
    }

    var stats: TripStats { remembered("stats") { TripStats(trips: $0) } }

    /// Lines and stations covered, worked out once per change of the trips rather than on every redraw.
    var progress: TravelProgress { remembered("progress") { TravelProgress.current(trips: $0) } }

    /// Every ride with a known delay, newest first.
    var delayRecords: [DelayRecord] { remembered("delays") { DelayHistory.records($0) } }

    /// Early ends and cancelled departures on the user's rides, newest first.
    var disruptionRecords: [DisruptionRecord] { remembered("disruptions") { DisruptionLog.records($0) } }

    /// Earlier trips prepared for ranking connections.
    var routeIndex: LearnedRoutes.Index { remembered("routes") { LearnedRoutes.Index(trips: $0) } }

    /// The ridden stretches for the network map.
    var rideSegments: [RideSegment] { remembered("segments") { RideSegments.segments(for: $0, map: OfflineNetwork.shared?.map) } }

    private func remembered<T>(_ key: String, _ make: ([TakenTrip]) -> T) -> T {
        let current = trips  // read through observation, so views update
        if let hit = memo[key], hit.revision == revision, let value = hit.value as? T { return value }
        let value = make(current)
        memo[key] = (revision, value)
        return value
    }

    func isTaken(_ journey: Journey) -> Bool {
        trips.contains { $0.journeyId == journey.id && $0.edited != true }
    }

    /// Checks the journey off as taken, or removes it again.
    func toggle(_ journey: Journey, advice: [Int: LegBoardingAdvice]) {
        if isTaken(journey) {
            trips.removeAll { $0.journeyId == journey.id && $0.edited != true }
        } else {
            trips.append(TakenTrip(journey: journey, advice: advice))
            trips.sort { $0.departure > $1.departure }
            Task { await resolveCurrentLocations() }
        }
        persist()
    }

    func delete(_ trip: TakenTrip) {
        trips.removeAll { $0.id == trip.id }
        persist()
    }

    /// Saves a trip the user changed by hand.
    func save(_ trip: TakenTrip) {
        guard let index = trips.firstIndex(where: { $0.id == trip.id }) else { return }
        trips[index] = trip
        trips.sort { $0.departure > $1.departure }
        persist()
    }

    func trip(id: UUID) -> TakenTrip? {
        trips.first { $0.id == id }
    }

    /// Records the exit the user actually wanted for one ride of a trip.
    func setExit(_ exit: PlatformExit, section: TrainSection?, tripId: UUID, legIndex: Int) {
        guard let index = trips.firstIndex(where: { $0.id == tripId }), trips[index].legs.indices.contains(legIndex) else { return }
        trips[index].legs[legIndex].exitId = exit.id
        trips[index].legs[legIndex].exitName = exit.name
        trips[index].legs[legIndex].section = section
        persist()
    }

    /// Takes the latest delays of a taken trip, e.g. from following it live.
    func update(journeyId: String, from journey: Journey) {
        guard let index = trips.firstIndex(where: { $0.journeyId == journeyId && $0.edited != true }) else { return }
        trips[index].update(from: journey)
        persist()
    }

    private var isSettling = false

    /// Reads the delays of trips that have ended again from the timetable service. A trip is recorded
    /// when it is ticked, often before it has run; what the delays grew to is only known afterwards,
    /// and only for a few hours.
    func settleDelays(client: BVGClient) async {
        guard !isSettling else { return }
        isSettling = true
        defer { isSettling = false }
        let due = trips.filter { $0.needsSettling() }.map(\.id)
        var changed = false
        for id in due {
            guard let recorded = self.trip(id: id) else { continue }
            if recorded.isPastSettleWindow() {
                mutate(id) { $0.delaysSettled = true }
                changed = true
                continue
            }
            var fresh: [Int: Leg] = [:]
            var cancelled: [Int: [CancelledDeparture]] = [:]
            var failed = false
            for (index, leg) in recorded.legs.enumerated() where leg.isTransit {
                guard let tripId = leg.tripId else { continue }
                if let found = try? await client.trip(id: tripId) { fresh[index] = found } else { failed = true }
                // Whether a departure was cancelled while waiting here: asked once, a miss isn't retried.
                if index > 0, leg.cancelledBefore == nil, let from = leg.originId, let arrived = recorded.legs[index - 1].arrival,
                   let took = leg.departure, took > arrived {
                    try? await Task.sleep(for: .milliseconds(300))
                    let minutes = min(60, Int(took.timeIntervalSince(arrived) / 60) + 2)
                    if let board = try? await client.departures(stopId: from, when: arrived.addingTimeInterval(-60), duration: minutes, results: 80) {
                        cancelled[index] = RideDisruptions.cancelledConnections(
                            departures: board, lineName: leg.lineName ?? "", direction: leg.direction,
                            arrivedAtStop: arrived, tookDeparture: took)
                    }
                }
            }
            mutate(id) { target in
                for (index, leg) in fresh where target.legs.indices.contains(index) { target.legs[index].update(from: leg) }
                for (index, found) in cancelled where target.legs.indices.contains(index) { target.legs[index].cancelledBefore = found }
                if !failed { target.delaysSettled = true }
            }
            changed = true
        }
        if changed { persist() }
    }

    private func mutate(_ id: UUID, _ change: (inout TakenTrip) -> Void) {
        guard let index = trips.firstIndex(where: { $0.id == id && $0.edited != true }) else { return }
        change(&trips[index])
    }

    /// Usual connections, for Today.
    var usual: [UsualTrip] { remembered("usual") { UsualTrips.find(in: $0) } }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(trips).write(to: fileURL, options: .atomic)
        } catch {
            saveError = "Could not save your trips: \(error.localizedDescription)"
        }
        CloudSync.shared.localChanged()
    }

    // MARK: iCloud

    /// Every trip as an item for iCloud sync.
    func syncItems() -> [SyncItem] {
        trips.compactMap { trip in
            SyncCoding.encode(trip).map { SyncItem(kind: SyncCoding.tripKind, id: trip.id.uuidString, payload: $0) }
        }
    }

    func canApply(_ item: SyncItem) -> Bool {
        item.kind == SyncCoding.tripKind && SyncCoding.decode(TakenTrip.self, from: item.payload) != nil
    }

    /// Takes the trips iCloud added, changed or removed.
    func applySync(_ outcome: SyncOutcome) {
        var changed = false
        let removed = Set(outcome.remove.compactMap(SyncItem.split).filter { $0.kind == SyncCoding.tripKind }.map(\.id))
        if !removed.isEmpty {
            trips.removeAll { removed.contains($0.id.uuidString) }
            changed = true
        }
        for item in outcome.apply where item.kind == SyncCoding.tripKind {
            guard let trip = SyncCoding.decode(TakenTrip.self, from: item.payload) else { continue }
            if let index = trips.firstIndex(where: { $0.id == trip.id }) { trips[index] = trip } else { trips.append(trip) }
            changed = true
        }
        guard changed else { return }
        trips.sort { $0.departure > $1.departure }
        persist()
    }
}

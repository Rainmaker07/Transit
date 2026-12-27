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
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-sampleTrips") {
            trips = SampleTrips.make()
            return
        }
        #endif
        if let data = try? Data(contentsOf: fileURL) {
            var decoded = try? JSONDecoder().decode([TakenTrip].self, from: data)
            if decoded == nil {
                // Something in the file can't be read. Keep a copy of it, and every trip that can be read:
                // the next save would otherwise replace the whole history.
                try? data.write(to: fileURL.deletingPathExtension().appendingPathExtension("damaged"), options: .atomic)
                decoded = (try? JSONDecoder().decode([Readable].self, from: data))?.compactMap(\.trip)
                saveError = "Some of your trips could not be read. A copy of the file was kept."
            }
            trips = (decoded ?? []).sorted { $0.departure > $1.departure }
        }
        Task { await resolveCurrentLocations() }
    }

    /// A trip, or nil when it can't be read.
    private struct Readable: Decodable {
        var trip: TakenTrip?
        init(from decoder: Decoder) { trip = try? TakenTrip(from: decoder) }
    }

    /// Replaces "Current Location" in every trip by the street address there, or for trips from
    /// before the position was kept, by "Near" the stop next to it.
    func resolveCurrentLocations() async {
        var changed = false
        for id in trips.filter({ !$0.currentLocationEnds.isEmpty }).map(\.id) {
            guard let recorded = self.trip(id: id) else { continue }
            for end in recorded.currentLocationEnds {
                var name: String?
                if let point = end.point { name = await AddressLookup.address(for: point) }
                if name == nil, end.point == nil { name = recorded.nearbyStopName(leg: end.leg, isStart: end.isStart) }
                // Onto the trip as it is now: it may have been changed while the address was looked up.
                guard let name, let index = trips.firstIndex(where: { $0.id == id }), trips[index].legs.indices.contains(end.leg) else { continue }
                trips[index].rename(leg: end.leg, isStart: end.isStart, to: name)
                changed = true
            }
        }
        if changed { persist() }
    }

    var stats: TripStats { remembered("stats") { TripStats(trips: $0) } }

    /// Lines and stations covered, and the ridden stretches for the network map. They take long enough to be
    /// felt, so `prepareHistory` works them out off the main thread; until then, the ones from before the last
    /// change, or nil.
    struct Network: Sendable {
        var progress: TravelProgress
        var segments: [RideSegment]
    }
    private(set) var network: Network?
    @ObservationIgnored private var networkRevision: Int?
    @ObservationIgnored private var preparing: Task<Void, Never>?

    /// What the history screen shows, worked out from the trips.
    private struct Prepared: Sendable {
        var network: Network
        var stats: TripStats
        var carbon: CarbonSavings.Total
        var reliability: [LineReliability]
        var delays: [DelayRecord]
        var disruptions: [DisruptionRecord]
        var usual: [UsualTrip]

        init(trips: [TakenTrip]) {
            network = Network(progress: TravelProgress.current(trips: trips),
                              segments: RideSegments.segments(for: trips, map: OfflineNetwork.shared?.map, buses: BusNetwork.bundled))
            stats = TripStats(trips: trips)
            carbon = CarbonSavings.total(trips)
            reliability = LineReliability.of(trips)
            delays = DelayHistory.records(trips)
            disruptions = DisruptionLog.records(trips)
            usual = UsualTrips.find(in: trips)
        }
    }

    /// Works out everything the history screen shows in the background, unless that is done for the trips as they are.
    func prepareHistory() async {
        while networkRevision != revision {
            if let preparing {
                await preparing.value
                continue
            }
            let task = Task { await workOutHistory() }
            preparing = task
            await task.value
        }
    }

    private func workOutHistory() async {
        let current = trips, at = revision
        let made = await Task.detached(priority: .userInitiated) { Prepared(trips: current) }.value
        if at == revision {
            memo["stats"] = (at, made.stats)
            memo["carbon"] = (at, made.carbon)
            memo["reliability"] = (at, made.reliability)
            memo["delays"] = (at, made.delays)
            memo["disruptions"] = (at, made.disruptions)
            memo["usual"] = (at, made.usual)
        }
        network = made.network
        networkRevision = at
        preparing = nil
    }

    var carbon: CarbonSavings.Total { remembered("carbon") { CarbonSavings.total($0) } }

    var reliability: [LineReliability] { remembered("reliability") { LineReliability.of($0) } }

    /// Every ride with a known delay, newest first.
    var delayRecords: [DelayRecord] { remembered("delays") { DelayHistory.records($0) } }

    /// Early ends and cancelled departures on the user's rides, newest first.
    var disruptionRecords: [DisruptionRecord] { remembered("disruptions") { DisruptionLog.records($0) } }

    /// Earlier trips prepared for ranking connections.
    var routeIndex: LearnedRoutes.Index { remembered("routes") { LearnedRoutes.Index(trips: $0) } }

    /// The numbers of a recap and the stretches ridden in it.
    struct RecapContent: Sendable {
        var recap: Recap
        var segments: [RideSegment]
    }

    func recap(period: Recap.Period, containing date: Date) async -> RecapContent {
        let key = "recap-\(period.rawValue)-\(Calendar.current.startOfDay(for: date).timeIntervalSince1970)"
        let current = trips, at = revision
        if let hit = memo[key], hit.revision == at, let value = hit.value as? RecapContent { return value }
        let made = await Task.detached(priority: .userInitiated) {
            RecapContent(recap: Recap(trips: current, period: period, containing: date),
                         segments: RideSegments.segments(for: Recap.trips(current, in: period, containing: date), map: OfflineNetwork.shared?.map, buses: BusNetwork.bundled))
        }.value
        if at == revision { memo[key] = (at, made) }
        return made
    }

    /// Works something out from the trips once per change of them.
    func remembered<T>(_ key: String, _ make: ([TakenTrip]) -> T) -> T {
        let current = trips  // read through observation, so views update
        if let hit = memo[key], hit.revision == revision, let value = hit.value as? T { return value }
        let value = make(current)
        memo[key] = (revision, value)
        return value
    }

    @ObservationIgnored private var suggested: (key: [Int], revision: Int, trip: SuggestedTrip?)?

    /// The trip usually taken from here at this hour. Today asks on every redraw, and it takes a look at every
    /// trip, so the answer holds for about 100 metres and five minutes.
    func suggestion(here: Coordinate?, now: Date = .now) -> SuggestedTrip? {
        let trips = trips  // read through observation, so views update
        var key: [Int] = [Int(now.timeIntervalSince1970 / 300)]
        if let here { key += [Int(here.latitude * 1000), Int(here.longitude * 1000)] }
        if let suggested, suggested.key == key, suggested.revision == revision { return suggested.trip }
        let trip = NextTripSuggester.best(from: trips, here: here, now: now)
        suggested = (key, revision, trip)
        return trip
    }

    func isTaken(_ journey: Journey) -> Bool {
        trips.contains { $0.journeyId == journey.id && $0.edited != true }
    }

    /// Whether this connection is in the history already, also when it was changed by hand since.
    func isRecorded(_ journey: Journey) -> Bool {
        isTaken(journey) || trips.contains { $0.isEdited(from: journey.id) }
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

    /// The trip was changed on the way: what is in the history for `old` becomes `journey`.
    func replace(_ old: Journey, with journey: Journey, database: ExitDatabase) {
        trips.removeAll { $0.journeyId == old.id && $0.edited != true }
        let advice = BoardingAdvisor.advice(for: journey, database: database)
        if !isTaken(journey) { trips.append(TakenTrip(journey: journey, advice: advice)) }
        trips.sort { $0.departure > $1.departure }
        Task { await resolveCurrentLocations() }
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
        // Asked for every minute of a trip, and most of the time nothing is new.
        var changed = trips[index]
        changed.update(from: journey)
        guard changed != trips[index] else { return }
        trips[index] = changed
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
                if mutate(id, { $0.delaysSettled = true }) { changed = true }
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
            let isNew = mutate(id) { target in
                for (index, leg) in fresh where target.legs.indices.contains(index) { target.legs[index].update(from: leg) }
                for (index, found) in cancelled where target.legs.indices.contains(index) { target.legs[index].cancelledBefore = found }
                if !failed { target.delaysSettled = true }
            }
            if isNew { changed = true }
        }
        if changed { persist() }
    }

    /// Returns whether the change made a difference.
    private func mutate(_ id: UUID, _ change: (inout TakenTrip) -> Void) -> Bool {
        guard let index = trips.firstIndex(where: { $0.id == id && $0.edited != true }) else { return false }
        var trip = trips[index]
        change(&trip)
        guard trip != trips[index] else { return false }
        trips[index] = trip
        return true
    }

    /// Usual connections, for Today.
    var usual: [UsualTrip] { remembered("usual") { UsualTrips.find(in: $0) } }

    @ObservationIgnored private var writing: Task<Void, Never>?

    /// Writes the trips to the disk, off the main thread and in the order of the changes: with a
    /// long history it takes long enough to be felt.
    private func persist() {
        let current = trips, url = fileURL, previous = writing
        writing = Task.detached(priority: .userInitiated) { [weak self] in
            await previous?.value
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(current).write(to: url, options: .atomic)
            } catch {
                let message = "Could not save your trips: \(error.localizedDescription)"
                await self?.report(message)
            }
        }
        CloudSync.shared.localChanged()
    }

    private func report(_ message: String) { saveError = message }

    // MARK: iCloud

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

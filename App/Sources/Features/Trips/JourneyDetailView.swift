import SwiftUI
import TransitKit

/// One journey: route map with the timeline on a glass sheet, and where to board each train.
/// Pull down to refresh delays, platforms and cancellations.
struct JourneyDetailView: View {
    @State private var loader: ConnectionLoader
    private var journey: Journey { loader.journey }
    @Environment(ExitStore.self) private var exitStore
    @Environment(TakenTripStore.self) private var takenTrips
    @Environment(\.bvgClient) private var client
    @Environment(WalkingStore.self) private var walking
    @Environment(LiveTripStore.self) private var liveTrip
    @Environment(LiftStatusStore.self) private var lifts
    @AppStorage(TimeStyle.key) private var scheduledTimes = true
    @AppStorage("hasDeutschlandticket") private var hasDeutschlandticket = false
    @AppStorage(RouteOptions.key) private var preferencesData = Data()

    /// Boarding advice, tight changes and stop changes, worked out once per journey, walking
    /// speed and exit data rather than on every redraw (toggling times, refreshing, scrolling).
    private final class Derived {
        struct Key: Equatable {
            var version: Int
            var speed: WalkingSpeed
            var exits: Int
        }
        var key: Key?
        var advice: [Int: LegBoardingAdvice] = [:]
        var tight: [Int: TightChange] = [:]
        var stopChanges: [Int: StopChange] = [:]
        var stopPoints: [Int: StopPointAdvice] = [:]
        var stopSides: [Int: RoadSide] = [:]
    }
    @State private var derived = Derived()

    init(journey: Journey) {
        _loader = State(initialValue: ConnectionLoader(journey))
    }

    private func worked() -> Derived {
        let database = exitStore.database
        let key = Derived.Key(version: loader.version, speed: walking.speed, exits: exitStore.revision)
        if derived.key == key { return derived }
        let advice = BoardingAdvisor.advice(for: journey, database: database)
        derived.advice = advice
        derived.tight = Dictionary(
            ChangeCheck.tightChanges(in: journey, speed: walking.speed,
                                     platformTime: PlatformWalk.platformTimes(advice, in: journey, speed: walking.speed))
                .map { ($0.nextLegIndex, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        derived.stopChanges = StopChange.changes(in: journey, index: StopPositions.index, exits: advice)
        derived.stopPoints = [:]
        derived.stopSides = [:]
        for (index, leg) in journey.legs.enumerated() where leg.isTransit {
            let point = StopPositions.index.boarding(for: leg)
            derived.stopPoints[index] = point
            derived.stopSides[index] = RoadSide.boarding(
                leg: leg, stop: point?.position.coordinate,
                approach: RoadSide.approach(before: index, in: journey, change: derived.stopChanges[index]?.from))
        }
        derived.key = key
        return derived
    }

    @State private var pulls = 0

    /// The full map, on one part of the way when `leg` is set.
    private struct MapRequest: Identifiable {
        var leg: Int?
        var id: Int { leg ?? -1 }
    }
    @State private var map: MapRequest?

    var body: some View {
        let work = worked()
        let advice = work.advice
        let tight = work.tight
        let stopChanges = work.stopChanges
        ScrollView {
            VStack(spacing: 0) {
                // Pulling down shows more of the map instead of leaving the top empty. It isn't stretched for
                // that: while refreshing, iOS holds the page down but still reports it at 0, and a map that
                // changes its size loses its view of the route.
                Color.clear
                    .frame(height: JourneyMap.height)
                    .overlay(alignment: .bottom) {
                        JourneyMap(legs: journey.legs, reachesUp: true, onOpen: { map = MapRequest() })
                            .frame(height: JourneyMap.height + JourneyMap.overhang)
                    }
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(scheduledTimes
                                 ? "\(Format.time(journey.legs.first?.plannedDeparture ?? journey.departure)) → \(Format.time(journey.legs.last?.plannedArrival ?? journey.arrival))"
                                 : "\(Format.time(journey.departure)) → \(Format.time(journey.arrival))")
                                .font(.title.weight(.heavy))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .accessibilityIdentifier("journeyTimes")
                            Spacer(minLength: 0)
                            TookTripButton(isTaken: takenTrips.isTaken(journey)) {
                                takenTrips.toggle(journey, advice: advice)
                                // A trip ticked before it ends is followed: alerts and the lock screen.
                                if takenTrips.isTaken(journey), LiveTripStore.canFollow(journey) {
                                    Task { await liveTrip.start(journey, advice: advice, speed: walking.speed) }
                                } else if liveTrip.isLive(journey) {
                                    liveTrip.stop()
                                }
                            }
                        }
                        if scheduledTimes, let change = arrivalChange {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("Now arriving \(Format.time(journey.arrival))")
                                    .font(.title3.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(change > 0 ? Color.red : Color.green)
                                Text("\(abs(change)) min \(change > 0 ? "late" : "early")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("nowArriving")
                        }
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("fareLine")
                        if RouteOptions.load(preferencesData).stepFree,
                           let note = StepFreeNote.text(journey, database: exitStore.database) {
                            Label(note, systemImage: "figure.roll")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("stepFreeNote")
                        }
                        Button {
                            scheduledTimes.toggle()
                        } label: {
                            Text(scheduledTimes ? "Scheduled times · tap for live" : "Live times · tap for scheduled")
                                .font(.caption.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("timeStyleToggle")
                        ArrivalRainLabel(journey: journey)
                        if loader.isRefreshing {
                            // The map lies over the spinner iOS shows at the top.
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Updating").font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityIdentifier("journeyUpdating")
                        } else if let error = loader.error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if let updated = loader.updated {
                            Text("Updated \(Format.time(updated))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("journeyUpdated")
                        }
                    }
                    if liveTrip.isLive(journey) {
                        AnotherWayCard()
                        LiveTripBanner()
                    }
                    DisruptionPanel(disruptions: journey.disruptions, lines: journey.transitLegs.compactMap(\.line))
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                            if let stay = journey.stays.first(where: { $0.legIndex == index }) {
                                StayRow(stay: stay, before: journey.legs.indices.contains(index - 1) ? journey.legs[index - 1] : nil, after: leg)
                            }
                            LegTimelineView(leg: leg, showOrigin: index == 0 || !leg.walking, isLast: index == journey.legs.count - 1,
                                            service: LegService.of(leg, departures: loader.boards[index] ?? []),
                                            tightChange: tight[index],
                                            canTimeWalk: takenTrips.isTaken(journey),
                                            stopPoint: work.stopPoints[index],
                                            stopSide: work.stopSides[index],
                                            stopChange: stopChanges[index],
                                            changePlatform: changePlatform(for: index, advice: advice),
                                            showOnMap: leg.walking ? { map = MapRequest(leg: index) } : nil) {
                                if let legAdvice = advice[index] {
                                    BoardingAdviceView(advice: legAdvice, arrivalStation: leg.destination.name,
                                                       remarks: journey.legs.dropFirst(index).prefix(3).flatMap { $0.remarks ?? [] },
                                                       facilities: lifts.facilities(for: legAdvice.platform),
                                                       walk: PlatformWalk.walk(for: legAdvice, product: leg.line?.product,
                                                                               speed: walking.speed))
                                        .task(id: legAdvice.platform.id) { await lifts.load(legAdvice.platform) }
                                } else if leg.isTransit, leg.line?.product?.hasPlatformPositions == true {
                                    NavigationLink {
                                        ExitEditorView(prefill: ExitEditorView.Prefill(leg: leg))
                                    } label: {
                                        Label("Add exits for \(leg.destination.name)", systemImage: "plus.circle")
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(cornerRadius: 34)
                .padding(.horizontal, 8)
                .offset(y: -30)
            }
        }
        // A tap when the pull takes, and another when the answer is there.
        .sensoryFeedback(.impact(weight: .medium), trigger: pulls)
        .sensoryFeedback(trigger: loader.isRefreshing) { was, now in
            was && !now ? (loader.error == nil ? .success : .error) : nil
        }
        .refreshable {
            pulls += 1
            // In a task of its own: redrawing the page cancels the one of the pull.
            await Task { await loader.pull(client: client) }.value
        }
        .task { await loader.loadBoards(client: client) }
        .task { await loader.loadShapes(client: client) }
        .task { await loader.keepCurrent(client: client, liveTrip: liveTrip) { walking.speed } }
        .onChange(of: liveTrip.updated) { _, _ in loader.take(from: liveTrip) }
        .fullScreenCover(item: $map) { request in
            ConnectionMapView(legs: journey.legs, selected: request.leg)
        }
        .background(GlassBackdrop())
        .ignoresSafeArea(edges: .top)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ShareLink(item: TripETA.message(for: journey)) {
                        Label("Share my arrival time", systemImage: "clock.badge.checkmark")
                    }
                    .accessibilityIdentifier("shareETA")
                    ShareLink(item: JourneyShare.text(for: journey)) {
                        Label("Share the connection", systemImage: "list.bullet")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share this trip")
                .accessibilityIdentifier("shareTrip")
            }
        }
    }

    /// The platform the walk to a bus or tram starts from: where the ride before it ends.
    private func changePlatform(for index: Int, advice: [Int: LegBoardingAdvice]) -> PlatformExitInfo? {
        guard let previous = journey.legs.indices.last(where: { $0 < index && journey.legs[$0].isTransit }) else { return nil }
        return advice[previous]?.platform
    }

    /// Minutes the arrival has moved from the timetable's, when it has.
    private var arrivalChange: Int? {
        guard let planned = journey.legs.last?.plannedArrival, let live = journey.arrival else { return nil }
        let minutes = Int((live.timeIntervalSince(planned) / 60).rounded())
        return minutes == 0 ? nil : minutes
    }

    private var summary: String {
        var parts = [Format.duration(journey.duration)]
        parts.append(journey.transfers == 0 ? "direct" : "\(journey.transfers) change\(journey.transfers == 1 ? "" : "s")")
        parts.append(FareAdvice.of(journey).summary(hasDeutschlandticket: hasDeutschlandticket))
        return parts.joined(separator: " · ")
    }
}

/// A small check mark: "I took this connection".
struct TookTripButton: View {
    let isTaken: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(isTaken ? "Taken" : "I took this", systemImage: isTaken ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(isTaken ? Color.white : Color.green)
                .background(isTaken ? Color.green : Color.green.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: isTaken) { _, taken in taken }
        .accessibilityIdentifier("tookTripButton")
        .accessibilityValue(isTaken ? "Taken" : "Not taken")
    }
}

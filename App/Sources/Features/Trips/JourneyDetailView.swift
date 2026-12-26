import MapKit
import SwiftUI
import TransitKit

/// One journey: route map with the timeline on a glass sheet, and where to board each train.
/// Pull down to refresh delays, platforms and cancellations.
struct JourneyDetailView: View {
    @State private var journey: Journey
    @State private var updated: Date?
    @State private var refreshError: String?
    @State private var isRefreshing = false
    /// Departure boards of the rides' first stops, by leg index, for frequencies the journey lacks.
    @State private var boards: [Int: [Departure]] = [:]
    @Environment(ExitStore.self) private var exitStore
    @Environment(TakenTripStore.self) private var takenTrips
    @Environment(\.bvgClient) private var client
    @Environment(WalkingStore.self) private var walking
    @Environment(LiveTripStore.self) private var liveTrip
    @Environment(LiftStatusStore.self) private var lifts
    @AppStorage(TimeStyle.key) private var scheduledTimes = true

    /// Boarding advice, tight changes and stop changes, worked out once per journey, walking
    /// speed and exit data rather than on every redraw (toggling times, refreshing, scrolling).
    private final class Derived {
        var key: Int?
        var advice: [Int: LegBoardingAdvice] = [:]
        var tight: [Int: TightChange] = [:]
        var stopChanges: [Int: StopChange] = [:]
        var stopPoints: [Int: StopPointAdvice] = [:]
        var stopSides: [Int: RoadSide] = [:]
    }
    @State private var derived = Derived()

    init(journey: Journey) {
        _journey = State(initialValue: journey)
    }

    private func worked() -> Derived {
        let database = exitStore.database
        var hasher = Hasher()
        hasher.combine(journey)
        hasher.combine(walking.speed)
        hasher.combine(exitStore.revision)
        let key = hasher.finalize()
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
                        JourneyMap(legs: journey.legs, reachesUp: true).frame(height: JourneyMap.height + JourneyMap.overhang)
                    }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scheduledTimes
                                 ? "\(Format.time(journey.legs.first?.plannedDeparture ?? journey.departure)) → \(Format.time(journey.legs.last?.plannedArrival ?? journey.arrival))"
                                 : "\(Format.time(journey.departure)) → \(Format.time(journey.arrival))")
                                .font(.title.weight(.heavy))
                                .monospacedDigit()
                            Text(summary).font(.subheadline).foregroundStyle(.secondary)
                            FareLine(journey: journey)
                            Button {
                                scheduledTimes.toggle()
                            } label: {
                                Label(scheduledTimes ? "Scheduled times · tap for live" : "Live times · tap for scheduled", systemImage: "clock")
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityIdentifier("timeStyleToggle")
                            ArrivalRainLabel(journey: journey)
                            if isRefreshing {
                                // The map lies over the spinner iOS shows at the top.
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text("Updating").font(.caption).foregroundStyle(.secondary)
                                }
                                .accessibilityIdentifier("journeyUpdating")
                            } else if let refreshError {
                                Label(refreshError, systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if let updated {
                                Text("Updated \(Format.time(updated))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("journeyUpdated")
                            }
                        }
                        Spacer()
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
                    if liveTrip.isLive(journey) {
                        LiveTripBanner()
                    }
                    DisruptionPanel(disruptions: journey.disruptions, lines: journey.transitLegs.compactMap(\.line))
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                            LegTimelineView(leg: leg, showOrigin: index == 0 || !leg.walking, isLast: index == journey.legs.count - 1,
                                            service: LegService.of(leg, departures: boards[index] ?? []),
                                            tightChange: tight[index],
                                            canTimeWalk: takenTrips.isTaken(journey),
                                            stopPoint: work.stopPoints[index],
                                            stopSide: work.stopSides[index],
                                            stopChange: stopChanges[index],
                                            changePlatform: changePlatform(for: index, advice: advice)) {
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
        .refreshable {
            isRefreshing = true
            defer { isRefreshing = false }
            // In a task of its own: redrawing the page cancels the one of the pull.
            await Task {
                #if DEBUG
                // Long enough for a screenshot of the page while it refreshes.
                if ProcessInfo.processInfo.arguments.contains("-slowRefresh") { try? await Task.sleep(for: .seconds(14)) }
                #endif
                await refresh()
                await loadBoards()
            }.value
        }
        .task { await loadBoards() }
        .task { await loadShapes() }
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

    private func refresh() async {
        guard let token = journey.refreshToken else {
            refreshError = "This connection can't be refreshed."
            return
        }
        do {
            let tickets = journey.tickets
            journey = try await client.refreshJourney(token: token, keeping: journey.addedWalks, remarks: true, tickets: true)
            if journey.tickets?.isEmpty ?? true { journey.tickets = tickets }
            updated = .now
            refreshError = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            refreshError = "Couldn't refresh: \(error.localizedDescription)"
        }
    }

    /// The connection list is fetched without the drawn route of each ride, to keep the search quick.
    /// They are filled in here, quietly: until then the map draws straight lines between the stops.
    private func loadShapes() async {
        guard journey.legs.contains(where: { $0.isTransit && ($0.polyline?.count ?? 0) < 2 }),
              let token = journey.refreshToken,
              let fresh = try? await client.refreshJourney(token: token) else { return }
        let freshRides = fresh.legs.filter(\.isTransit)
        // As they are now: the connection may have been refreshed meanwhile.
        let rides = journey.legs.indices.filter { journey.legs[$0].isTransit }
        // Only the shapes are taken over, ride by ride; walks added by the planner stay as they are.
        guard freshRides.count == rides.count, !Task.isCancelled else { return }
        for (index, ride) in zip(rides, freshRides) where (journey.legs[index].polyline?.count ?? 0) < 2 {
            guard ride.line?.name == journey.legs[index].line?.name, let shape = ride.polyline else { continue }
            journey.legs[index].polyline = shape
        }
    }

    /// Fetches the departure board at the start of each ride whose frequency or next run is unknown.
    private func loadBoards() async {
        await withTaskGroup(of: (Int, [Departure])?.self) { group in
            for (index, leg) in journey.legs.enumerated() where leg.isTransit {
                let known = LegService.of(leg)
                guard known.minInterval == nil || known.next == nil,
                      let start = leg.plannedDeparture ?? leg.departure else { continue }
                group.addTask { [client] in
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

    private var summary: String {
        var parts = [Format.duration(journey.duration)]
        parts.append(journey.transfers == 0 ? "direct" : "\(journey.transfers) change\(journey.transfers == 1 ? "" : "s")")
        if let destination = journey.legs.last?.destination.name { parts.append(destination) }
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

/// A leg drawn as a line diagram: stops as rings on a coloured bar, walks as dotted lines.
struct LegTimelineView<Extra: View>: View {
    let leg: Leg
    let showOrigin: Bool
    let isLast: Bool
    var service: LegService?
    var tightChange: TightChange?
    /// "I walked this" only appears once the trip is marked as taken.
    var canTimeWalk = false
    /// For a bus or tram: the stopping point it leaves from, when the stop has several.
    var stopPoint: StopPointAdvice?
    /// Which side of the road the bus or tram leaves from, for the road-side setting.
    var stopSide: RoadSide?
    /// For a bus or tram after another ride: how to get to its stopping point.
    var stopChange: StopChange?
    /// The platform that change starts from, so a missing exit can be added.
    var changePlatform: PlatformExitInfo?
    @State private var addingExit = false
    @ViewBuilder var extra: () -> Extra
    @Environment(WalkingStore.self) private var walking
    @Environment(AppRouter.self) private var router
    @State private var timing = false
    @AppStorage("describeRoadSide") private var describeRoadSide = false
    @AppStorage(TimeStyle.key) private var scheduledTimes = true
    @Environment(WeatherStore.self) private var weather
    @State private var rain: WalkRain?
    @State private var ground: GroundAdvice?

    /// The timetable's time, or the live one when the switch for live times is on.
    private func shown(_ scheduled: Date?, _ live: Date?) -> Date? {
        scheduledTimes ? (scheduled ?? live) : (live ?? scheduled)
    }

    private var color: Color { leg.walking ? Color.gray.opacity(0.5) : LineColors.background(for: leg.line) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showOrigin {
                stopRow(time: shown(leg.plannedDeparture, leg.departure), delay: leg.walking ? nil : leg.departureDelay, name: leg.origin.name, place: leg.origin,
                        platform: leg.departurePlatform, bold: !leg.walking)
            }
            HStack(alignment: .top, spacing: 8) {
                Color.clear.frame(width: 52)
                bar.frame(width: 18)
                VStack(alignment: .leading, spacing: 8) {
                    if leg.walking {
                        HStack(spacing: 8) {
                            Text(walkText).font(.caption).foregroundStyle(.secondary)
                            if canTimeWalk, let distance = leg.distance, distance > 0 {
                                Button("I walked this") { timing = true }
                                    .font(.caption)
                                    .accessibilityIdentifier("timeWalkButton")
                            }
                        }
                        .sheet(isPresented: $timing) { WalkCalibrationView(distance: leg.distance) }
                        .task(id: leg.departure) { rain = await weather.walkOutlook(for: leg) }
                        .task(id: leg.departure) {
                            guard leg.walking, let start = leg.departure ?? leg.plannedDeparture,
                                  let end = leg.arrival ?? leg.plannedArrival, end > .now,
                                  let place = leg.origin.coordinate else { ground = nil; return }
                            ground = await weather.groundAdvice(near: place, at: start)
                        }
                        if let message = ground?.message ?? ground?.warning {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(message, systemImage: "snowflake")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.cyan)
                                if let warning = ground?.warning, warning != message {
                                    Text("German Weather Service: \(warning)").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("walkGround")
                        }
                        if let message = rain?.message {
                            Label(message, systemImage: "cloud.rain.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("walkRain")
                        }
                    } else {
                        HStack(spacing: 6) {
                            LineBadge(line: leg.line, compact: true)
                            Text("to \(leg.direction ?? leg.destination.name)").font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            if leg.cancelled { Text("Cancelled").font(.caption.bold()).foregroundStyle(.red) }
                        }
                        if let stopChange {
                            StopChangeCard(change: stopChange, speed: walking.speed,
                                           addExit: changePlatform == nil ? nil : { addingExit = true })
                                .sheet(isPresented: $addingExit) {
                                    if let changePlatform {
                                        NavigationStack { ExitEditorView(prefill: nil, editing: changePlatform) }
                                    }
                                }
                        } else if stopPoint?.position.label != nil || (describeRoadSide && stopSide != nil) {
                            StopPointLabel(advice: stopPoint, line: leg.line?.name ?? "",
                                           side: describeRoadSide ? stopSide : nil)
                        }
                        if let occupancy = leg.occupancy {
                            OccupancyIcon(occupancy: occupancy, showsLabel: true)
                                .accessibilityIdentifier("legOccupancy")
                        }
                        DisruptionNote(disruptions: leg.disruptions)
                        if let tightChange {
                            Label("Tight change: about \(Int((tightChange.needed / 60).rounded(.up))) min at your pace, \(max(0, Int(tightChange.available / 60))) min in the timetable",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("tightChange")
                        }
                        if let service, !service.isEmpty {
                            ServiceLine(service: service)
                        }
                        if let stopovers = leg.stopovers, stopovers.count > 2 {
                            // Counted the German way: every stop after boarding, the destination included.
                            let stops = stopovers.count - 1
                            DisclosureGroup("\(stops) \(stops == 1 ? "stop" : "stops") · \(Format.duration(rideTime))") {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(Array(stopovers.dropFirst().dropLast().enumerated()), id: \.offset) { _, stopover in
                                        StopoverRow(stopover: stopover, product: leg.line?.product)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                                .accessibilityIdentifier("stopoverList")
                            }
                            .font(.caption)
                        } else if let stopovers = leg.stopovers, stopovers.count == 2 {
                            Text("1 stop · \(Format.duration(rideTime))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        extra()
                    }
                }
                .padding(.vertical, 8)
            }
            if isLast {
                stopRow(time: shown(leg.plannedArrival, leg.arrival), delay: leg.walking ? nil : leg.arrivalDelay, name: leg.destination.name, place: leg.destination,
                        platform: leg.arrivalPlatform, bold: true, final: true)
            } else if !leg.walking {
                stopRow(time: shown(leg.plannedArrival, leg.arrival), delay: leg.arrivalDelay, name: leg.destination.name, place: leg.destination,
                        platform: leg.arrivalPlatform, bold: true)
            }
        }
    }

    private var rideTime: TimeInterval? {
        guard let start = leg.departure, let end = leg.arrival else { return nil }
        return end.timeIntervalSince(start)
    }

    private var walkText: String {
        let minutes = rideTime.map { " · \(Int($0 / 60)) min" } ?? ""
        // A walk is timed at the user's own speed, not the timetable's.
        if let distance = leg.distance, distance > 0 {
            let minutes = walking.minutes(forMeters: distance)
            var text = "Walk \(distance) m · \(minutes) min"
            if let extra = ground?.extra(forWalkOf: minutes) { text += " · +\(extra.minutes) min for \(extra.reason)" }
            return text
        }
        return "Change\(minutes)"
    }

    @ViewBuilder private var bar: some View {
        if leg.walking {
            Rectangle()
                .fill(.clear)
                .overlay(VerticalLine().stroke(Color.gray.opacity(0.6), style: StrokeStyle(lineWidth: 3, dash: [1, 6], dashPhase: 0)).frame(width: 3))
                .frame(minHeight: 24)
        } else {
            HStack { Spacer(); color.frame(width: 6); Spacer() }
        }
    }

    /// A stop opens its board, on the tab for the ride it belongs to: the train, not the bus at the same station.
    @ViewBuilder private func stopName(_ name: String, place: Place, bold: Bool) -> some View {
        let text = Text(name).font(.subheadline.weight(bold ? .bold : .regular))
        if place.isStop {
            Button {
                router.openBoard(place, kind: BoardKind(product: leg.walking ? nil : leg.line?.product))
            } label: {
                (text + Text(" ") + Text(Image(systemName: "chevron.right")).font(.caption2).foregroundColor(.secondary))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the departures here")
        } else {
            text.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stopRow(time: Date?, delay: Int?, name: String, place: Place, platform: String?, bold: Bool, final: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Format.time(time))
                .font(.subheadline.weight(bold ? .bold : .regular))
                .monospacedDigit()
                .fixedSize()
                .frame(width: 52, alignment: .leading)
            ZStack {
                if final {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
                } else {
                    Circle().fill(.white).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(color, lineWidth: 4))
                }
            }
            .frame(width: 18)
            stopName(name, place: place, bold: bold)
            DelayText(seconds: delay, showsOnTime: true)
            Spacer()
            if let platform {
                Text("Pl. \(platform)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// "every 10 min · next 14:32 +2" under a ride.
struct ServiceLine: View {
    let service: LegService

    var body: some View {
        HStack(spacing: 6) {
            if let frequency = service.frequencyText {
                Label(frequency, systemImage: "arrow.triangle.2.circlepath")
            }
            if service.frequencyText != nil, service.next != nil {
                Text("·")
            }
            if let next = service.next {
                Text("next \(Format.time(next.bestTime))")
                    .monospacedDigit()
                DelayText(seconds: next.delay)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("legService")
    }
}

/// A vertical line shape for dotted walking segments.
private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

struct JourneyMap: View {
    let legs: [Leg]
    /// At the top of a page that can be pulled down, `height + overhang` tall.
    var reachesUp = false
    /// The part seen at the top of the page.
    static let height: CGFloat = 260
    /// How far it reaches above the screen, unseen until the page is pulled down.
    static let overhang: CGFloat = 340
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        GeometryReader { proxy in
            map
                .onChange(of: view(width: proxy.size.width), initial: true) { _, view in
                    if let view { camera = .rect(view.rect) }
                }
        }
    }

    /// What the map shows, comparable so that it only moves when the route or the width changes.
    private struct Visible: Equatable {
        var x, y, width, height: Double
        var rect: MKMapRect { MKMapRect(x: x, y: y, width: width, height: height) }
    }

    /// The whole route in the part that is seen, between the status bar and the card.
    private func view(width: CGFloat) -> Visible? {
        let points = legs.flatMap(route).map { MKMapPoint($0) }
        guard reachesUp, width > 100, let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max(), let middle = points.first else { return nil }
        let side = 45.0, above = 64.0, below = 36.0
        // Map units per point on the screen; a very short way isn't shown closer than about 600 metres across.
        let closest = 600 * MKMapPointsPerMeterAtLatitude(middle.coordinate.latitude) / width
        let scale = max((right - left) / (width - 2 * side), (bottom - top) / (Self.height - above - below), closest)
        let whole = Self.height + Self.overhang
        let centre = Self.overhang + above + (Self.height - above - below) / 2
        return Visible(x: (left + right) / 2 - width / 2 * scale, y: (top + bottom) / 2 - centre * scale,
                       width: width * scale, height: whole * scale)
    }

    private var map: some View {
        Map(position: $camera) {
            ForEach(Array(legs.enumerated()), id: \.offset) { _, leg in
                let points = route(for: leg)
                if points.count > 1 {
                    if leg.walking {
                        MapPolyline(coordinates: points)
                            .stroke(.gray, style: StrokeStyle(lineWidth: 3, dash: [4, 4]))
                    } else {
                        MapPolyline(coordinates: points)
                            .stroke(LineColors.background(for: leg.line), lineWidth: 6)
                    }
                }
            }
            if let start = legs.first?.origin.coordinate {
                Marker(legs.first?.origin.name ?? "", systemImage: "circle.fill", coordinate: start.cl)
                    .tint(.blue)
            }
            if let end = legs.last?.destination.coordinate {
                Marker(legs.last?.destination.name ?? "", systemImage: "flag.fill", coordinate: end.cl)
                    .tint(.red)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
        .overlay(alignment: .bottomTrailing) {
            if let end = legs.last?.destination.coordinate {
                Button {
                    NavigationApp.current.openWalkingDirections(to: end, name: legs.last?.destination.name ?? "Destination", mode: .transit)
                } label: {
                    Label("Open in \(NavigationApp.current.name)", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassCapsule()
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityIdentifier("openInMaps")
            }
        }
    }

    private func route(for leg: Leg) -> [CLLocationCoordinate2D] {
        if let polyline = leg.polyline, polyline.count > 1 { return polyline.map(\.cl) }
        if let stopovers = leg.stopovers {
            let points = stopovers.compactMap(\.stop.coordinate).map(\.cl)
            if points.count > 1 { return points }
        }
        return [leg.origin.coordinate, leg.destination.coordinate].compactMap { $0?.cl }
    }
}

/// One stop on the way: the timetable time in a fixed column, the live delay next to it, then the name.
struct StopoverRow: View {
    let stopover: Stopover
    var product: Product?
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Format.time(stopover.plannedTime))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .strikethrough(stopover.cancelled)
                .fixedSize()
                .frame(width: 46, alignment: .leading)
            Group {
                if stopover.cancelled {
                    Image(systemName: "xmark").foregroundStyle(.red)
                } else if let delay = stopover.delay {
                    let minutes = delay / 60
                    Text(minutes == 0 ? "+0" : minutes > 0 ? "+\(minutes)" : "\(minutes)")
                        .foregroundStyle(minutes >= 1 ? Color.red : Color.green)
                        .bold()
                        .monospacedDigit()
                }
            }
            .fixedSize()
            .frame(width: 30, alignment: .leading)
            Button {
                router.openBoard(stopover.stop, kind: BoardKind(product: product))
            } label: {
                Text(stopover.stop.name)
                    .strikethrough(stopover.cancelled)
                    .foregroundStyle(stopover.cancelled ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!stopover.stop.isStop)
            .accessibilityHint("Shows the departures here")
            if let occupancy = Occupancy(loadFactor: stopover.loadFactor) {
                OccupancyIcon(occupancy: occupancy)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

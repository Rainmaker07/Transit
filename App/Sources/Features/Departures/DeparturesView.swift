import SwiftUI
import TransitKit

struct DeparturesView: View {
    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location
    @Environment(RecentPlaces.self) private var recents
    @Environment(SavedPlaces.self) private var saved

    @Environment(AppRouter.self) private var router
    @State private var path: [Place] = []
    /// The kind of service to show first on the board opened from a connection.
    @State private var firstKind: BoardKind?
    @State private var nearby: [Place] = []
    @State private var nearbyError: String?
    @State private var pulls = 0
    @State private var isSearching = false
    /// No position after a while: say so rather than go on looking.
    @State private var gaveUp = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Button {
                        isSearching = true
                    } label: {
                        Label("Search stations and stops", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("searchStops")
                }
                if !saved.favourites.isEmpty {
                    Section("Favourites") {
                        ForEach(saved.favourites) { stop in
                            NavigationLink(value: stop) { PlaceRow(place: stop) }
                                .accessibilityIdentifier("favouriteStopRow")
                        }
                        .onDelete { offsets in for stop in offsets.map({ saved.favourites[$0] }) { saved.toggleFavourite(stop) } }
                        .onMove { saved.moveFavourites(from: $0, to: $1) }
                    }
                }
                Section("Nearby") {
                    if location.isDenied {
                        Text("Allow location access in Settings to see nearby stops.")
                            .foregroundStyle(.secondary)
                    } else if let nearbyError {
                        Text(nearbyError).foregroundStyle(.secondary)
                    } else if nearby.isEmpty, gaveUp, location.coordinate == nil {
                        Text("Couldn't find your position. Pull down to try again, or search for a stop.")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("noPosition")
                    } else if nearby.isEmpty {
                        HStack { ProgressView(); Text("Finding stops near you…").foregroundStyle(.secondary) }
                    } else {
                        ForEach(nearby) { stop in
                            NavigationLink(value: stop) { PlaceRow(place: stop) }
                                .swipeActions(edge: .leading) { starButton(stop) }
                        }
                    }
                }
                if recents.stops.contains(where: { !saved.isFavourite($0) }) {
                    Section("Recent") {
                        ForEach(recents.stops.filter { !saved.isFavourite($0) }) { stop in
                            NavigationLink(value: stop) { PlaceRow(place: stop) }
                                .swipeActions(edge: .leading) { starButton(stop) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(GlassBackdrop())
            .navigationTitle("Boards")
            .navigationDestination(for: Place.self) { StationDeparturesView(stop: $0, firstKind: path.first == $0 ? firstKind : nil) }
            .onChange(of: path) { _, new in if new.isEmpty { firstKind = nil } }
            .onChange(of: router.pendingBoard) { _, _ in openPendingBoard() }
            .onAppear { openPendingBoard() }
            .sheet(isPresented: $isSearching) {
                PlaceSearchView(title: "Departures", stopsOnly: true) { path.append($0) }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: pulls)
            .refreshable {
                pulls += 1
                gaveUp = false
                _ = await location.current(maxAge: 30, wait: 8)
                gaveUp = location.coordinate == nil
                await loadNearby()
            }
            .onAppear { location.request() }
            .task(id: location.authorization) {
                guard location.isAuthorized, location.coordinate == nil else { return }
                try? await Task.sleep(for: .seconds(12))
                if !Task.isCancelled { gaveUp = location.coordinate == nil }
            }
            .task(id: location.coordinate) { await loadNearby() }
            .task { await recents.fillMissingLines(client: client) }
        }
    }

    private func starButton(_ stop: Place) -> some View {
        Button { saved.toggleFavourite(stop) } label: {
            Label(saved.isFavourite(stop) ? "Remove" : "Favourite", systemImage: saved.isFavourite(stop) ? "star.slash" : "star")
        }
        .tint(.yellow)
    }

    /// A station tapped in a connection: show its board, on the kind of service that was tapped.
    private func openPendingBoard() {
        guard let pending = router.pendingBoard else { return }
        router.pendingBoard = nil
        recents.add(pending.stop)
        firstKind = pending.kind
        path = [pending.stop]
    }

    private func loadNearby() async {
        guard let coordinate = location.coordinate else { return }
        if let cached = DepartureCache.nearby(near: coordinate) {
            nearby = cached.items
            nearbyError = nil
            if cached.age < 120 { return }
        }
        do {
            nearby = try await client.nearbyStops(near: coordinate, results: 12, maxDistance: 800, withLines: true)
            DepartureCache.store(nearby: nearby, near: coordinate)
            nearbyError = nearby.isEmpty ? "No stops within 800 m." : nil
        } catch is CancellationError {
        } catch {
            // The stops already shown are still nearby.
            if nearby.isEmpty { nearbyError = error.localizedDescription }
        }
    }
}

struct StationDeparturesView: View {
    let stop: Place
    var firstKind: BoardKind?

    @Environment(\.bvgClient) private var client
    @Environment(RecentPlaces.self) private var recents
    @Environment(SavedPlaces.self) private var saved

    @State private var departures: [Departure] = []
    /// When `departures` were loaded.
    @State private var loadedAt: Date?
    @State private var error: String?
    @State private var isLoading = true
    @State private var selectedKind: BoardKind?

    private var kinds: [BoardKind] {
        let present = Set(departures.map { BoardKind(product: $0.line?.product) })
        return BoardKind.allCases.filter(present.contains)
    }

    private var kind: BoardKind? {
        if let selectedKind, kinds.contains(selectedKind) { return selectedKind }
        if let firstKind, kinds.contains(firstKind) { return firstKind }
        return kinds.first
    }

    @State private var pulls = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.name).font(.largeTitle.weight(.heavy)).fixedSize(horizontal: false, vertical: true)
                    Text("Live departures").font(.subheadline).foregroundStyle(.secondary)
                    let escalators = EscalatorIndex.bundled?.escalators(at: stop.name) ?? []
                    if !escalators.isEmpty {
                        Label("\(escalators.count) escalator\(escalators.count == 1 ? "" : "s") at this station · running or not is unknown",
                              systemImage: "figure.stair.stepper")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                            .accessibilityIdentifier("escalatorCount")
                    }
                }
                .padding(.horizontal, 4)

                if kinds.count > 1 {
                    HStack(spacing: 4) {
                        ForEach(kinds) { item in
                            Button { selectedKind = item } label: {
                                Text(item.title)
                                    .font(.subheadline.weight(item == kind ? .bold : .semibold))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                                    .background(item == kind ? Color(.systemBackground) : .clear, in: Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                    .glassPanel(cornerRadius: 24)
                }

                if let error, departures.isEmpty {
                    ErrorBanner(message: error) { Task { await load() } }
                } else if let error, let loadedAt {
                    // Old times must not look like live ones.
                    Label("Times from \(Format.time(loadedAt)). Couldn't update: \(error)", systemImage: "wifi.exclamationmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("oldTimes")
                } else if !isLoading && departures.isEmpty {
                    ContentUnavailableView("No departures", systemImage: "clock",
                                           description: Text("Nothing leaves in the next hour."))
                }

                DisruptionPanel(disruptions: Disruption.collect(departures.map { ($0.line, $0.remarks) }),
                                lines: departures.compactMap(\.line),
                                title: "Disruptions here")

                if kind == .busTram {
                    StopPointsPanel(points: StopPositions.index.points(at: stop))
                }

                if let kind {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        // Without the ones that have left since the board was loaded.
                        let coming = departures.filter {
                            BoardKind(product: $0.line?.product) == kind
                                && ($0.bestTime ?? .distantFuture) > context.date.addingTimeInterval(-30)
                        }
                        if coming.isEmpty {
                            Text("All departures loaded have left.").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            DepartureBoard(kind: kind, departures: Array(coming.prefix(12)), now: context.date) { departure in
                                AnyView(TripDetailView(tripId: departure.tripId, line: departure.line,
                                                       direction: departure.direction, highlightStop: stop))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .background(GlassBackdrop())
        .solidTopBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { saved.toggleFavourite(stop) } label: {
                    Image(systemName: saved.isFavourite(stop) ? "star.fill" : "star")
                        .foregroundStyle(saved.isFavourite(stop) ? Color.yellow : Color.accentColor)
                }
                .sensoryFeedback(.selection, trigger: saved.isFavourite(stop))
                .accessibilityLabel(saved.isFavourite(stop) ? "Remove from favourites" : "Add to favourites")
                .accessibilityIdentifier("favouriteStar")
            }
        }
        .overlay { if isLoading && departures.isEmpty { ProgressView() } }
        .sensoryFeedback(.impact(weight: .medium), trigger: pulls)
        .refreshable {
            pulls += 1
            await load()
        }
        .task {
            recents.add(stop)
            // Show what is remembered at once; reload only when it is getting old.
            var skipFirst = false
            if let cached = DepartureCache.departures(for: stop.id) {
                departures = cached.items
                loadedAt = Date.now.addingTimeInterval(-cached.age)
                isLoading = false
                skipFirst = cached.age < DepartureCache.freshFor
            }
            // Reload every 30 seconds while the screen is visible.
            while !Task.isCancelled {
                if !skipFirst { await load() }
                skipFirst = false
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func load() async {
        defer { isLoading = false }
        do {
            departures = try await client.departures(stopId: stop.id, duration: 60, remarks: true)
                .sorted { ($0.bestTime ?? .distantFuture) < ($1.bestTime ?? .distantFuture) }
            DepartureCache.store(departures, for: stop.id)
            loadedAt = .now
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private extension View {
    /// A bar behind the clock and the back button, so that the list doesn't show through them once scrolled.
    func solidTopBar() -> some View {
        safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 0).background(.bar) }
    }
}

struct DepartureRow: View {
    let departure: Departure
    var now: Date = .now

    var body: some View {
        HStack(spacing: 10) {
            LineBadge(line: departure.line)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(departure.direction ?? "")
                        .fixedSize(horizontal: false, vertical: true)
                        .strikethrough(departure.cancelled)
                    if !departure.disruptions.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Disruption")
                    }
                }
                HStack(spacing: 6) {
                    Text(Format.time(departure.plannedWhen)).monospacedDigit()
                    DelayText(seconds: departure.delay)
                    if let platform = departure.platform {
                        Text("Pl. \(platform)")
                            .foregroundStyle(departure.platformChanged ? Color.orange : Color.secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if departure.cancelled {
                Text("Cancelled").font(.caption.bold()).foregroundStyle(.red)
            } else {
                Text(Format.relative(departure.bestTime, now: now))
                    .font(.headline)
                    .monospacedDigit()
            }
        }
    }
}

/// One vehicle run: its stops and route.
struct TripDetailView: View {
    let tripId: String
    let line: Line?
    let direction: String?
    /// The stop you came from the board of.
    var highlightStop: Place?

    @Environment(\.bvgClient) private var client
    @AppStorage(TimeStyle.key) private var scheduledTimes = true
    @State private var trip: Leg?
    @State private var error: String?
    @State private var showingMap = false

    private var color: Color { LineColors.background(for: line) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 10) {
                        LineBadge(line: line)
                        Text("to \(direction ?? trip?.destination.name ?? "")")
                            .font(.title2.weight(.heavy))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 4)
                    if let trip {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array((trip.stopovers ?? []).enumerated()), id: \.offset) { index, stopover in
                                    row(stopover, here: index == hereIndex, now: context.date).id(index)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .glassPanel(cornerRadius: 24)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("tripStops")
                        if showingMap {
                            JourneyMap(legs: [trip])
                                .frame(height: 280)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .id("map")
                        }
                        Button(showingMap ? "Hide the map" : "Show the map") {
                            showingMap.toggle()
                            if showingMap {
                                Task {
                                    try? await Task.sleep(for: .milliseconds(100))
                                    withAnimation { proxy.scrollTo("map", anchor: .bottom) }
                                }
                            }
                        }
                        .font(.body.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .glassPanel(cornerRadius: 24)
                        .accessibilityIdentifier("showTripMap")
                    } else if let error {
                        ErrorBanner(message: error) { Task { await load() } }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                }
                .padding(14)
            }
            .task {
                await load()
                // The list opens at your stop, with one or two before it in sight.
                guard let index = hereIndex, index > 3 else { return }
                try? await Task.sleep(for: .milliseconds(150))
                proxy.scrollTo(index - 2, anchor: .top)
            }
        }
        .background(GlassBackdrop())
        .solidTopBar()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Where your stop is in the list. A big station has several stops of its own in the timetable
    /// (the bus may call at a street beside it), so without the same one the closest counts.
    private var hereIndex: Int? {
        guard let stop = highlightStop, let stopovers = trip?.stopovers else { return nil }
        if let index = stopovers.firstIndex(where: { StopID.same(stop.id, $0.stop.id) }) { return index }
        guard let here = stop.coordinate else { return nil }
        let near = stopovers.enumerated()
            .compactMap { index, stopover in stopover.stop.coordinate.map { (index: index, distance: here.distance(to: $0)) } }
            .min { $0.distance < $1.distance }
        return near.flatMap { $0.distance < 400 ? $0.index : nil }
    }

    private func row(_ stopover: Stopover, here: Bool, now: Date) -> some View {
        let passed = !here && (stopover.bestTime ?? .distantFuture) < now.addingTimeInterval(-30)
        let platform = stopover.departurePlatform ?? stopover.arrivalPlatform
        return HStack(spacing: 10) {
            Text(Format.time(scheduledTimes ? (stopover.plannedTime ?? stopover.bestTime) : stopover.bestTime))
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .fixedSize()
                .frame(minWidth: 48, alignment: .leading)
            Circle()
                .fill(passed ? Color.secondary.opacity(0.35) : color)
                .frame(width: here ? 18 : 12, height: here ? 18 : 12)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(stopover.stop.name)
                    .font(.subheadline.weight(here ? .bold : .regular))
                    .strikethrough(stopover.cancelled)
                if here {
                    Text(["Your stop", platform.map { "Pl. \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if !here, let platform {
                Text("Pl. \(platform)").font(.caption).foregroundStyle(.secondary)
            }
            if stopover.cancelled {
                Text("Cancelled").font(.caption.bold()).foregroundStyle(.red)
            } else if !passed {
                DelayText(seconds: stopover.delay, showsOnTime: true)
            }
        }
        .foregroundStyle(passed ? Color.secondary : Color.primary)
        .padding(.vertical, 9)
        .padding(.horizontal, 8)
        .background(here ? color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, -8)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            trip = try await client.trip(id: tripId)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The stopping points of a bus or tram stop with several: their signs and which lines leave from
/// each, towards which next stop.
struct StopPointsPanel: View {
    let points: [StopPosition]
    @State private var expanded = false

    var body: some View {
        if points.count > 1 {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(sorted) { point in
                        HStack(alignment: .top, spacing: 10) {
                            Text(point.label ?? "·")
                                .font(.subheadline.weight(.heavy))
                                .frame(minWidth: 28, minHeight: 28)
                                .background(Color.blue.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(point.lines.keys.sorted(by: lineOrder), id: \.self) { line in
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        LineBadge(line: Line(name: line, product: point.product(of: line)), compact: true)
                                        Text(towards(point.lines[line] ?? []))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            Button {
                                StopChangeCard.openWalkingDirections(to: point.coordinate, name: point.title)
                            } label: {
                                Image(systemName: "map")
                            }
                            .accessibilityLabel("Show \(point.title) in Maps")
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("\(points.count) stopping points", systemImage: "signpost.right.and.left.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .padding(14)
            .glassPanel(cornerRadius: 22)
            .accessibilityIdentifier("stopPointsPanel")
        }
    }

    private var sorted: [StopPosition] {
        points.sorted { ($0.label ?? "~") < ($1.label ?? "~") }
    }

    private func towards(_ next: [String]) -> String {
        next.isEmpty ? "Last stop" : "next: " + next.joined(separator: " / ")
    }

    private func lineOrder(_ a: String, _ b: String) -> Bool {
        let na = Int(a.filter(\.isNumber)) ?? 0, nb = Int(b.filter(\.isNumber)) ?? 0
        return na != nb ? na < nb : a < b
    }
}

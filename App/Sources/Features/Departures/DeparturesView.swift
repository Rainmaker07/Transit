import SwiftUI
import TransitKit

struct DeparturesView: View {
    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location
    @Environment(RecentPlaces.self) private var recents

    @Environment(AppRouter.self) private var router
    @State private var path: [Place] = []
    /// The kind of service to show first on the board opened from a connection.
    @State private var firstKind: BoardKind?
    @State private var nearby: [Place] = []
    @State private var nearbyError: String?
    @State private var isSearching = false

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
                Section("Nearby") {
                    if location.isDenied {
                        Text("Allow location access in Settings to see nearby stops.")
                            .foregroundStyle(.secondary)
                    } else if let nearbyError {
                        Text(nearbyError).foregroundStyle(.secondary)
                    } else if nearby.isEmpty {
                        HStack { ProgressView(); Text("Finding stops near you…").foregroundStyle(.secondary) }
                    } else {
                        ForEach(nearby) { stop in
                            NavigationLink(value: stop) { PlaceRow(place: stop) }
                        }
                    }
                }
                if !recents.stops.isEmpty {
                    Section("Recent") {
                        ForEach(recents.stops) { stop in
                            NavigationLink(value: stop) { PlaceRow(place: stop) }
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
            .refreshable { await loadNearby() }
            .onAppear { location.request() }
            .task(id: location.coordinate) { await loadNearby() }
            .task { await recents.fillMissingLines(client: client) }
        }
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

    @State private var departures: [Departure] = []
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
                        DepartureBoard(
                            kind: kind,
                            departures: Array(departures.filter { BoardKind(product: $0.line?.product) == kind }.prefix(12)),
                            now: context.date
                        ) { departure in
                            AnyView(TripDetailView(tripId: departure.tripId, line: departure.line,
                                                   direction: departure.direction, highlightStopId: stop.id))
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .background(GlassBackdrop())
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isLoading && departures.isEmpty { ProgressView() } }
        .refreshable { await load() }
        .task {
            recents.add(stop)
            // Show what is remembered at once; reload only when it is getting old.
            var skipFirst = false
            if let cached = DepartureCache.departures(for: stop.id) {
                departures = cached.items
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
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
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
    var highlightStopId: String?

    @Environment(\.bvgClient) private var client
    @State private var trip: Leg?
    @State private var error: String?

    var body: some View {
        List {
            if let trip {
                Section {
                    JourneyMap(legs: [trip])
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    ForEach(Array((trip.stopovers ?? []).enumerated()), id: \.offset) { _, stopover in
                        let isHere = highlightStopId.map { StopID.same($0, stopover.stop.id) } ?? false
                        HStack {
                            Text(Format.time(stopover.bestTime))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(stopover.stop.name)
                                .fontWeight(isHere ? .bold : .regular)
                                .strikethrough(stopover.cancelled)
                            Spacer()
                            if let platform = stopover.departurePlatform ?? stopover.arrivalPlatform {
                                Text("Pl. \(platform)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if let error {
                ErrorBanner(message: error) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .scrollContentBackground(.hidden)
        .background(GlassBackdrop())
        .navigationTitle("\(line?.name ?? "") \(direction ?? "")")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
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

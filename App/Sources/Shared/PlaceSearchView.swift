import SwiftUI
import TransitKit

/// A sheet to find a stop, address or point of interest. Places the user goes to often and stops
/// nearby come first, and known places show while the server is still searching.
struct PlaceSearchView: View {
    let title: String
    var stopsOnly = false
    var offerCurrentLocation = true
    let onSelect: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location
    @Environment(RecentPlaces.self) private var recents
    @Environment(TripHistory.self) private var history
    @Environment(TakenTripStore.self) private var takenTrips
    @Environment(SavedPlaces.self) private var saved

    @State private var query = ""
    /// The server's latest answer, and the text it answered.
    @State private var remote: [Place] = []
    @State private var remoteQuery = ""
    @State private var nearby: [Place] = []
    @State private var error: String?
    @State private var isSearching = false
    @State private var waitingForLocation = false

    private var text: String { query.trimmingCharacters(in: .whitespaces) }

    /// Places the user has used, and how often; worked out when the sheet opens, not at every letter.
    @State private var known: [Place] = []
    @State private var usage: [String: Int] = [:]

    var body: some View {
        let results = ranked
        NavigationStack {
            List {
                if text.isEmpty {
                    if offerCurrentLocation && !stopsOnly {
                        Button {
                            location.request()
                            if let coordinate = location.coordinate {
                                choose(.currentLocation(coordinate))
                            } else {
                                waitingForLocation = true
                            }
                        } label: {
                            Label(location.coordinate == nil ? "Current Location (locating…)" : "Current Location",
                                  systemImage: "location.fill")
                        }
                        .disabled(location.isDenied)
                    }
                    if !saved.favourites.isEmpty {
                        Section("Favourites") {
                            ForEach(saved.favourites) { place in
                                Button { choose(place) } label: { row(withLines(place)) }
                            }
                        }
                    }
                    // Not twice in one list.
                    let recentPlaces = (stopsOnly ? recents.stops : recents.places).filter { !saved.isFavourite($0) }
                    if !recentPlaces.isEmpty {
                        Section("Recent") {
                            ForEach(recentPlaces) { place in
                                Button { choose(place) } label: { row(withLines(place)) }
                            }
                        }
                    }
                    if !nearby.isEmpty {
                        Section("Nearby") {
                            ForEach(nearby.prefix(6)) { place in
                                Button { choose(place) } label: { row(place) }
                            }
                        }
                    }
                } else {
                    if results.isEmpty {
                        if let error {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(error).foregroundStyle(.secondary)
                                Button("Try again") { Task { await search(immediately: true) } }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("retrySearch")
                            }
                        } else if !isSearching && remoteQuery == text {
                            ContentUnavailableView.search(text: query)
                        }
                    } else {
                        ForEach(results) { place in
                            Button { choose(place) } label: { row(place) }
                                .accessibilityIdentifier("placeResult")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: stopsOnly ? "Station or stop" : "Stop, address or place")
            .overlay(alignment: .top) {
                if isSearching && results.isEmpty { ProgressView().padding() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: query) { await search() }
            .task(id: location.coordinate == nil) { await loadNearby() }
            .task { await recents.fillMissingLines(client: client) }
            .onChange(of: location.coordinate) { _, coordinate in
                if waitingForLocation, let coordinate { choose(.currentLocation(coordinate)) }
            }
            .onAppear {
                location.request()
                known = usedPlaces()
                usage = usageCounts()
            }
        }
    }

    private func row(_ place: Place) -> PlaceRow {
        PlaceRow(place: place, distance: distance(to: place))
    }

    private func distance(to place: Place) -> Int? {
        guard place.id != "current-location" else { return nil }
        if let here = location.coordinate, let there = place.coordinate {
            return Int(here.distance(to: there))
        }
        return place.distance
    }

    /// A stored place with the lines a fresher copy (nearby or just found) knows.
    private func withLines(_ place: Place) -> Place {
        guard place.lines == nil else { return place }
        let key = PlaceRanking.usageKey(place)
        if let fresh = (remote + nearby).first(where: { PlaceRanking.usageKey($0) == key }) {
            var place = place
            place.lines = fresh.lines
            return place
        }
        return place
    }

    // MARK: Ranking

    private var ranked: [Place] {
        guard !text.isEmpty else { return [] }
        // While the server is busy with the newest letters, keep its last answer where it still fits.
        let current = remoteQuery == text ? remote : remote.filter { PlaceRanking.matches($0, query: text) }
        let results = PlaceRanking.rank(
            query: text,
            remote: current,
            known: known,
            usage: usage,
            nearby: nearby,
            location: location.coordinate
        )
        return stopsOnly ? results.filter(\.isStop) : results
    }

    /// Places the user has used, each once.
    private func usedPlaces() -> [Place] {
        var seen = Set<String>()
        let all = [saved.home, saved.work].compactMap { $0 } + saved.favourites + recents.places + history.entries.reversed().flatMap { [$0.from, $0.to] }
        return all.filter { place in
            place.id != "current-location" && (!stopsOnly || place.isStop) && seen.insert(PlaceRanking.usageKey(place)).inserted
        }
    }

    /// How often each place was used: saved as Home or Work, picked, searched, or travelled through.
    private func usageCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for place in [saved.home, saved.work].compactMap({ $0 }) + saved.favourites { counts[PlaceRanking.usageKey(place), default: 0] += 3 }
        for place in recents.places { counts[PlaceRanking.usageKey(place), default: 0] += 1 }
        for entry in history.entries {
            for place in [entry.from, entry.to] where place.id != "current-location" {
                counts[PlaceRanking.usageKey(place), default: 0] += 1
            }
        }
        for trip in takenTrips.trips {
            for leg in trip.legs where leg.isTransit {
                for id in [leg.originId, leg.destinationId].compactMap({ $0 }) {
                    counts["stop:" + StopID.normalize(id), default: 0] += 1
                }
            }
        }
        return counts
    }

    // MARK: Loading

    private func choose(_ place: Place) {
        recents.add(place)
        onSelect(place)
        dismiss()
    }

    private func loadNearby() async {
        guard let coordinate = location.coordinate else { return }
        if let stops = try? await client.nearbyStops(near: coordinate, results: 20,
                                                     maxDistance: Int(PlaceRanking.nearbyRadius), withLines: true) {
            nearby = stops
        }
    }

    private func search(immediately: Bool = false) async {
        let text = self.text
        guard text.count >= 2 else {
            remote = []
            remoteQuery = text
            error = nil
            isSearching = false
            return
        }
        // Debounce: a newer keystroke cancels this task during the sleep.
        if !immediately { try? await Task.sleep(for: .milliseconds(150)) }
        guard !Task.isCancelled else { return }
        error = nil
        isSearching = true
        // An older search ending late must not hide that the newer one is still running.
        defer { if self.text == text { isSearching = false } }
        do {
            // A lighter search: fewer results, and the lines at each stop come from the app's own data.
            let found = try await client.searchLocations(text, results: 10, stopsOnly: stopsOnly, withLines: false)
            guard !Task.isCancelled else { return }
            let lines = await Task.detached(priority: .userInitiated) {
                found.map { LocalStopLines.bundled.lines(for: $0) }
            }.value
            guard !Task.isCancelled else { return }
            remote = zip(found, lines).map { place, lines in
                var place = place
                if place.lines == nil { place.lines = lines }
                return place
            }
            remoteQuery = text
            error = nil
        } catch is CancellationError {
        } catch let urlError as URLError where urlError.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PlaceRow: View {
    let place: Place
    var distance: Int?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let lines = place.lines, !lines.isEmpty {
                    StopLines(lines: lines)
                } else if place.isStop {
                    ProductIcons(products: place.products)
                }
            }
            Spacer()
            if let meters = distance ?? place.distance {
                Text(Self.format(meters)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    static func format(_ meters: Int) -> String {
        meters < 1000 ? "\(meters) m" : String(format: "%.1f km", Double(meters) / 1000)
    }

    private var icon: String {
        if place.id == "current-location" { return "location.fill" }
        if place.isStop { return "tram.fill" }
        if place.isPointOfInterest { return "star" }
        return "mappin"
    }
}

/// The lines of a stop as badges, S-Bahn first, with "+N" for the rest.
struct StopLines: View {
    let lines: [Line]
    var limit = 16

    var body: some View {
        let sorted = PlaceRanking.sortedLines(lines)
        FlowLayout(spacing: 3) {
            ForEach(sorted.prefix(limit), id: \.name) { line in
                LineBadge(line: line, compact: true)
            }
            if sorted.count > limit {
                Text("+\(sorted.count - limit)")
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sorted.map(\.name).joined(separator: ", "))
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    /// The views' own sizes: SwiftUI asks for the layout several times over, and measuring is the slow part.
    func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

    func updateCache(_ cache: inout [CGSize], subviews: Subviews) { cache = makeCache(subviews: subviews) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let rows = arrange(cache, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        var y = bounds.minY
        for row in arrange(cache, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices where subviews.indices.contains(index) {
                let size = cache[index]
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ sizes: [CGSize], width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, size) in sizes.enumerated() {
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

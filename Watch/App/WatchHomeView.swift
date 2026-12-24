import SwiftUI
import TransitKit

/// The first screen: the trip you are on, your next trip, Home and Work, and the stops around you.
struct WatchHomeView: View {
    @Environment(WatchStore.self) private var store
    @Environment(LocationProvider.self) private var location
    @State private var nearby: [Place] = []
    /// Where `nearby` was loaded for.
    @State private var nearbyAt: Coordinate?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let followed = store.followed {
                        NavigationLink { FollowedTripView() } label: { FollowedCard(trip: followed.trip) }
                            .accessibilityIdentifier("followedTrip")
                    }
                    if let due = nextCommute {
                        NavigationLink {
                            ConnectionsView(from: due.plan.from, to: due.plan.to, title: due.plan.name, upcoming: due)
                        } label: {
                            WatchRow(symbol: "calendar", title: due.plan.name,
                                     subtitle: "\(due.timing == .arriveBy ? "Arrive by" : "Leave at") \(Format.time(due.due))")
                        }
                    }
                    if let home = store.state.home {
                        NavigationLink { ConnectionsView(from: nil, to: home, title: "Home") } label: {
                            WatchRow(symbol: "house.fill", title: "Home", subtitle: home.name)
                        }
                    }
                    if let work = store.state.work {
                        NavigationLink { ConnectionsView(from: nil, to: work, title: "Work") } label: {
                            WatchRow(symbol: "briefcase.fill", title: "Work", subtitle: work.name)
                        }
                    }
                    if store.state.home == nil, store.state.work == nil {
                        Text("Set Home and Work in Flink on your iPhone, then open it once so they arrive here.")
                            .font(.caption).foregroundStyle(.secondary).wraps()
                            .watchCard()
                    }
                    NavigationLink { WatchSearchView() } label: { WatchRow(symbol: "magnifyingglass", title: "Search") }
                    stops("Nearby", nearby)
                    stops("Recent stops", recent)
                    if location.isDenied {
                        Text("Location is off for Flink. Turn it on in the watch's Settings › Privacy & Security › Location Services.")
                            .font(.caption2).foregroundStyle(.secondary).wraps()
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            .background(WatchBackdrop())
            .navigationTitle("Flink")
        }
        .task(id: location.coordinate) { await loadNearby() }
    }

    private var nextCommute: WatchState.Upcoming? { store.state.nextTrip()?.upcoming }

    private var recent: [Place] {
        let shown = Set(nearby.map(\.id))
        return Array(store.state.recentStops.filter { !shown.contains($0.id) }.prefix(5))
    }

    @ViewBuilder
    private func stops(_ title: String, _ places: [Place]) -> some View {
        if !places.isEmpty {
            Text(title).font(.footnote.weight(.bold)).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(places) { place in
                NavigationLink { StopView(stop: place) } label: {
                    WatchRow(symbol: "clock", title: place.name, subtitle: place.distance.map { "\($0) m" })
                }
            }
        }
    }

    private func loadNearby() async {
        guard let here = location.coordinate else { return }
        // Not again for a few steps.
        if let nearbyAt, !nearby.isEmpty, abs(nearbyAt.latitude - here.latitude) < 0.0009, abs(nearbyAt.longitude - here.longitude) < 0.0015 { return }
        // The watch often has no connection for a moment after the wrist is raised.
        for wait in [2, 5, 15, 0] {
            if let found = try? await BVGClient().nearbyStops(near: here, results: 4, maxDistance: 1000) {
                nearby = found
                nearbyAt = here
                return
            }
            guard wait > 0, (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
        }
    }
}

/// A row with a symbol, a name and a line below it.
struct WatchRow: View {
    let symbol: String
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).wraps()
                if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(.secondary).wraps() }
            }
        }
        .watchCard()
    }
}

/// The trip under way, with its countdown.
private struct FollowedCard: View {
    let trip: WatchState.Trip
    @Environment(WatchStore.self) private var store

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text("To \(trip.destination)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).wraps()
                if let journey = store.journey {
                    let step = TripStep.current(on: journey, speed: store.state.speed, at: context.date)
                    StepHeader(text: StepText(step, journey: journey, trip: trip, now: context.date), now: context.date)
                } else {
                    Text("Arrive \(Format.time(trip.arrival))").font(.headline)
                }
            }
            .watchCard(tint: Color.blue.opacity(0.35))
        }
    }
}

/// Finds a stop or address by dictation, the keyboard or the ones used lately.
struct WatchSearchView: View {
    @Environment(WatchStore.self) private var store
    @State private var text = ""
    @State private var results: [Place] = []
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Stop or address", text: $text)
                if let error { Text(error).font(.caption).foregroundStyle(.orange).wraps() }
                ForEach(text.isEmpty ? store.state.recents : results) { place in
                    NavigationLink {
                        if place.isStop { StopView(stop: place) } else { ConnectionsView(from: nil, to: place, title: place.name) }
                    } label: {
                        WatchRow(symbol: place.isStop ? "tram.fill" : "mappin", title: place.name)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
        .background(WatchBackdrop())
        .navigationTitle("Search")
        .task(id: text) {
            let query = text.trimmingCharacters(in: .whitespaces)
            guard query.count > 1 else { results = []; error = nil; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                let found = try await BVGClient().searchLocations(query, results: 8)
                guard !Task.isCancelled else { return }
                results = found
                error = found.isEmpty ? "Nothing found." : nil
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

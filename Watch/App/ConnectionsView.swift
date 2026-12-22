import SwiftUI
import TransitKit

/// The next connections to a place, from where you are or from a given start.
struct ConnectionsView: View {
    /// Nil for the current position.
    let from: Place?
    let to: Place
    let title: String
    var upcoming: WatchState.Upcoming?
    var sample: [Journey]?

    @Environment(WatchStore.self) private var store
    @Environment(LocationProvider.self) private var location
    @State private var journeys: [Journey]?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(from.map { "From \($0.name)" } ?? "From where you are").font(.caption2).foregroundStyle(.secondary).wraps()
                    Text("To \(to.name)").font(.subheadline.weight(.semibold)).wraps()
                }
                .padding(.horizontal, 6)
                if let error {
                    Text(error).font(.caption).foregroundStyle(.orange).wraps()
                    Button("Try again") { Task { await load() } }
                }
                if let journeys = sample ?? journeys {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        let coming = journeys.filter { ($0.departure ?? .distantPast) > context.date.addingTimeInterval(-60) }
                        VStack(spacing: 6) {
                            if coming.isEmpty, error == nil { Text("No connection found.").font(.caption).foregroundStyle(.secondary) }
                            ForEach(coming) { journey in
                                NavigationLink { JourneyView(journey: journey) } label: { ConnectionRow(journey: journey, now: context.date) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 4)
        }
        .background(WatchBackdrop())
        .navigationTitle(title)
        .task {
            guard sample == nil else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func load() async {
        guard let begin = await origin() else {
            if !Task.isCancelled {
                error = location.isDenied
                    ? "Location is off for Flink. Turn it on in the watch's Settings › Privacy & Security › Location Services."
                    : "Your position isn't known yet. Try again in a moment."
            }
            return
        }
        do {
            let found = try await WatchData.connections(from: begin, to: to, upcoming: upcoming, state: store.state)
            guard !Task.isCancelled else { return }
            journeys = found
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func origin() async -> Place? {
        if let from { return from }
        location.request()
        // A position from a few minutes ago would start the trip at the wrong stop.
        for _ in 0..<40 {
            if let here = location.coordinate, let at = location.updatedAt, Date.now.timeIntervalSince(at) < 120 { return .currentLocation(here) }
            if location.isDenied || Task.isCancelled { return nil }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return location.coordinate.map(Place.currentLocation)
    }
}

private struct ConnectionRow: View {
    let journey: Journey
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Format.relative(journey.departure, now: now)).font(.title3.weight(.heavy)).monospacedDigit().fixedSize()
                DelayText(seconds: journey.legs.first?.departureDelay)
                Spacer(minLength: 2)
                Text(Format.duration(journey.duration)).font(.caption2).foregroundStyle(.secondary).fixedSize()
            }
            LineRow(journey: journey)
            if journey.transitLegs.contains(where: \.cancelled) {
                Text("Cancelled").font(.caption2.bold()).foregroundStyle(.red)
            }
            Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))").font(.caption).foregroundStyle(.secondary).monospacedDigit().wraps()
        }
        .watchCard()
    }
}

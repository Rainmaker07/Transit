import SwiftUI
import TransitKit

/// The next departures from a stop, kept up to date while it is open.
struct StopView: View {
    let stop: Place
    @State private var departures: [Departure]?
    @State private var error: String?

    init(stop: Place, sample: [Departure]? = nil) {
        self.stop = stop
        _departures = State(initialValue: sample)
        isSample = sample != nil
    }

    private let isSample: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text(stop.name).font(.headline).wraps().padding(.horizontal, 6)
                NavigationLink { ConnectionsView(from: nil, to: stop, title: stop.name) } label: {
                    Label("Go here", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.subheadline.weight(.semibold))
                        .watchCard(tint: Color.blue.opacity(0.35))
                }
                .buttonStyle(.plain)
                if let error { Text(error).font(.caption).foregroundStyle(.orange).wraps() }
                if let departures {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        let coming = departures.filter { ($0.bestTime ?? .distantPast) > context.date.addingTimeInterval(-30) }
                        VStack(spacing: 6) {
                            if coming.isEmpty { Text("Nothing leaves in the next hour.").font(.caption).foregroundStyle(.secondary) }
                            ForEach(coming.prefix(20)) { DepartureRow(departure: $0, now: context.date) }
                        }
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 4)
        }
        .background(WatchBackdrop())
        .task {
            guard !isSample else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(45))
            }
        }
    }

    private func load() async {
        do {
            let found = try await BVGClient().departures(stopId: stop.id, duration: 60, results: 40)
            departures = found.sorted { ($0.bestTime ?? .distantFuture) < ($1.bestTime ?? .distantFuture) }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct DepartureRow: View {
    let departure: Departure
    let now: Date

    var body: some View {
        // The direction has a line to itself: next to the time, long names would break into pieces.
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                LineBadge(line: departure.line, compact: true)
                if let platform = departure.platform {
                    Text("Pl. \(platform)").font(.caption2).foregroundStyle(departure.platformChanged ? .orange : .secondary).wraps()
                }
                Spacer(minLength: 2)
                if departure.cancelled {
                    Text("Cancelled").font(.caption2.bold()).foregroundStyle(.red).fixedSize()
                } else {
                    DelayText(seconds: departure.delay)
                    Text(Format.relative(departure.bestTime, now: now)).font(.subheadline.weight(.bold)).monospacedDigit().fixedSize()
                }
            }
            Text(departure.direction ?? "").font(.caption).strikethrough(departure.cancelled).wraps()
        }
        .watchCard()
    }
}

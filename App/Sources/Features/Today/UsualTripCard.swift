import SwiftUI
import TransitKit

/// "Your usual 7:45 U8 to Hermannstraße · 2 min late", around the time the user usually leaves.
struct UsualTripCard: View {
    var refreshTick = 0
    @Environment(TakenTripStore.self) private var taken
    @Environment(\.bvgClient) private var client
    @Environment(AppRouter.self) private var router
    @State private var departure: Departure?
    @State private var loaded = false
    /// The trip `departure` belongs to.
    @State private var loadedTrip: String?

    var body: some View {
        VStack {
            if let due = UsualTrips.due(taken.usual, at: .now) {
                Button { plan(due.trip) } label: { card(due.trip, at: due.at) }
                    .buttonStyle(.plain)
                    .task(id: "\(due.trip.id)#\(refreshTick)") {
                        // Delays change while the card is on screen.
                        while !Task.isCancelled {
                            await load(due.trip, at: due.at)
                            try? await Task.sleep(for: .seconds(60))
                        }
                    }
            }
        }
    }

    private func card(_ trip: UsualTrip, at time: Date) -> some View {
        HStack(spacing: 12) {
            LineBadge(line: Line(name: trip.lineName, product: trip.product))
            VStack(alignment: .leading, spacing: 3) {
                Text("Your usual \(trip.time) to \(trip.destination)")
                    .font(.subheadline.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("From \(trip.origin)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if let departure {
                    Text(UsualTrips.status(of: departure))
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(color(departure))
                        .fixedSize()
                    if !departure.cancelled, let when = departure.bestTime {
                        Text(Format.time(when)).font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                } else if loaded {
                    Text("No live data").font(.caption).foregroundStyle(.secondary).fixedSize()
                } else {
                    ProgressView()
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 24)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("usualTripCard")
    }

    private func color(_ departure: Departure) -> Color {
        if departure.cancelled { return .red }
        let delay = departure.delay ?? 0
        return delay >= 180 ? .orange : delay >= 60 ? .yellow : .green
    }

    private func load(_ trip: UsualTrip, at time: Date) async {
        if loadedTrip != trip.id {
            loadedTrip = trip.id
            departure = nil
            loaded = false
        }
        let departures = try? await client.departures(stopId: trip.originId, when: time.addingTimeInterval(-10 * 60), duration: 25)
        guard !Task.isCancelled else { return }
        // Without an answer the last known state stays.
        if let departures { departure = UsualTrips.match(trip, at: time, in: departures) }
        loaded = true
    }

    private func plan(_ trip: UsualTrip) {
        guard let destinationId = trip.destinationId else {
            router.tab = .routes
            return
        }
        router.plan(from: Place(kind: .stop, id: trip.originId, name: trip.origin),
                    to: Place(kind: .stop, id: destinationId, name: trip.destination))
    }
}

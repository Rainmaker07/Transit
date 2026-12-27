import SwiftUI
import TransitKit

/// The warning when the followed trip no longer works, with the way to another one.
struct AnotherWayCard: View {
    @Environment(LiveTripStore.self) private var liveTrip

    var body: some View {
        if let journey = liveTrip.journey, liveTrip.isActive, let broken = TripBreak.of(journey) {
            VStack(alignment: .leading, spacing: 10) {
                Label(broken.title, systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(broken.message)
                    .font(.subheadline)
                Button {
                    liveTrip.showAnotherWay = true
                } label: {
                    Text("Find another way")
                        .bold()
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(.white)
                        .contentShape(Capsule())
                        .glassCapsule(tint: .blue)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("findAnotherWay")
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .glassPanel(cornerRadius: 26, tint: Color.orange.opacity(0.14))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("anotherWayCard")
        }
    }
}

/// New connections from where you will be when the old one breaks. Choosing one follows it instead.
struct AnotherWayView: View {
    let old: Journey
    let broken: TripBreak

    @Environment(\.bvgClient) private var client
    @Environment(\.dismiss) private var dismiss
    @Environment(ExitStore.self) private var exitStore
    @Environment(LiveTripStore.self) private var liveTrip
    @Environment(TakenTripStore.self) private var takenTrips
    @Environment(WalkingStore.self) private var walking
    @State private var found: [Journey]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                    if let found {
                        if found.isEmpty {
                            Text("No other connection was found for now.")
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                        }
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, journey in
                            card(journey, soonest: index == 0 && found.count > 1)
                        }
                    } else if let error {
                        ErrorBanner(message: error) { Task { await load() } }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
                .padding(14)
            }
            .background(GlassBackdrop())
            .navigationTitle("Another way")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { await load() }
        }
    }

    private var subtitle: String {
        var text = "From \(broken.from.name)"
        if let line = broken.arrivingLine { text += ", where your \(line) arrives at \(Format.clock(broken.time))," }
        return text + " to \(broken.to.name)"
    }

    private func card(_ journey: Journey, soonest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.clock(journey.arrival))
                    .font(.title2.weight(.heavy))
                    .monospacedDigit()
                Text("arrival").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if soonest { Text("Soonest").font(.subheadline.weight(.bold)).foregroundStyle(.green) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(journey.transitLegs.enumerated()), id: \.offset) { _, leg in
                        LineBadge(line: leg.line)
                    }
                }
            }
            Text(detail(journey))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                take(journey)
            } label: {
                Text("Take this instead")
                    .bold()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(.white)
                    .contentShape(Capsule())
                    .glassCapsule(tint: .blue)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("takeInstead")
        }
        .padding(16)
        .glassPanel(cornerRadius: 26)
    }

    /// "U8 at 16:52 from platform 2. Board at the front. 1 change."
    private func detail(_ journey: Journey) -> String {
        guard let index = journey.legs.firstIndex(where: \.isTransit) else { return "On foot." }
        let ride = journey.legs[index]
        var text = "\(ride.line?.name ?? "Ride") at \(Format.clock(ride.departure ?? ride.plannedDeparture))"
        if ride.origin.name != broken.from.name { text += " from \(ride.origin.name)" }
        if let platform = ride.departurePlatform { text += ", platform \(platform)" }
        text += "."
        if let option = BoardingAdvisor.advice(forLegAt: index, of: journey.legs, database: exitStore.database)?.recommended {
            text += " \(option.section.instruction)."
        }
        let changes = journey.transfers
        return text + (changes == 0 ? " Direct." : " \(changes) change\(changes == 1 ? "" : "s").")
    }

    private func load() async {
        error = nil
        do {
            let journeys: [Journey]
            if broken.stops.isEmpty {
                journeys = try await client.journeys(from: broken.from, to: broken.to, time: .departure(broken.time),
                                                     results: 6, settings: .saved, remarks: true).journeys
            } else {
                journeys = try await client.journeys(from: broken.from, to: broken.to, stops: broken.stops,
                                                     time: .departure(broken.time), settings: .saved)
            }
            found = Array(journeys.filter(broken.offers).sorted { ($0.arrival ?? .distantFuture) < ($1.arrival ?? .distantFuture) }.prefix(3))
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func take(_ journey: Journey) {
        let advice = BoardingAdvisor.advice(for: journey, database: exitStore.database)
        takenTrips.replace(old, with: broken.ridden(old, then: journey), database: exitStore.database)
        Task {
            if LiveTripStore.canFollow(journey) {
                await liveTrip.start(journey, advice: advice, speed: walking.speed)
            }
        }
        dismiss()
    }
}

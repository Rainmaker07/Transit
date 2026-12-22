import SwiftUI
import TransitKit

/// One connection, ride by ride, with a button to follow it.
struct JourneyView: View {
    let journey: Journey
    @Environment(WatchStore.self) private var store
    @State private var advice: [Int: LegBoardingAdvice] = [:]
    @State private var showingTrip = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))").font(.title3.weight(.heavy)).monospacedDigit().wraps()
                Button {
                    if store.isFollowing(journey) {
                        showingTrip = true
                    } else {
                        Task {
                            // Where to board goes along, so it must be known first.
                            let advice = await store.advice(for: journey)
                            showingTrip = true
                            await store.start(journey, advice: advice)
                        }
                    }
                } label: {
                    Label(store.isFollowing(journey) ? "Show my trip" : "Take this trip", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .watchCard(tint: Color.green.opacity(0.35))
                }
                .buttonStyle(.plain)
                .disabled((journey.arrival ?? .distantPast) < .now || journey.refreshToken == nil)
                LegList(journey: journey,
                        hints: advice.compactMapValues { $0.recommended?.section.instruction },
                        exits: advice.compactMapValues { $0.recommended?.exit.name })
            }
            .padding(.horizontal, 4)
        }
        .background(WatchBackdrop())
        .navigationDestination(isPresented: $showingTrip) { FollowedTripView() }
        .task { advice = await store.advice(for: journey) }
    }
}

/// The trip being followed: what to do now, then the whole way.
struct FollowedTripView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let trip = store.followed?.trip {
                    if let journey = store.journey {
                        TimelineView(.periodic(from: .now, by: 5)) { context in
                            let step = TripStep.current(on: journey, speed: store.state.speed, at: context.date)
                            StepCard(text: StepText(step, journey: journey, trip: trip, now: context.date), now: context.date)
                        }
                        HStack(spacing: 4) {
                            Text("Arrive \(Format.time(journey.arrival))").font(.subheadline.weight(.semibold)).monospacedDigit().wraps()
                            DelayText(seconds: journey.legs.last?.arrivalDelay, showsOnTime: true)
                        }
                        .padding(.horizontal, 6)
                    } else if store.error == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let error = store.error {
                        Text(error).font(.caption).foregroundStyle(.orange).wraps()
                    }
                    if let journey = store.journey {
                        LegList(journey: journey, hints: trip.hints, exits: trip.exits)
                    }
                    Button("Stop following", role: .destructive) {
                        store.stop()
                        dismiss()
                    }
                } else {
                    Text("No trip to follow right now.").font(.caption).foregroundStyle(.secondary).wraps()
                }
            }
            .padding(.horizontal, 4)
        }
        .background(WatchBackdrop())
        .navigationTitle("Your trip")
        .task {
            while !Task.isCancelled {
                await store.refreshIfStale()
                try? await Task.sleep(for: .seconds(45))
            }
        }
    }
}

/// The current step's countdown and where it happens.
struct StepHeader: View {
    let text: StepText
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: text.symbol).foregroundStyle(.tint)
                Text(text.title).font(.subheadline.weight(.semibold)).wraps()
                Spacer(minLength: 2)
                if let line = text.line { LineBadge(line: line, compact: true) }
            }
            if let end = text.end, end > now {
                Text(timerInterval: now...end, countsDown: true)
                    .font(.title.weight(.heavy))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
            }
            Text(text.place).font(.headline).wraps()
        }
    }
}

private struct StepCard: View {
    let text: StepText
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            StepHeader(text: text, now: now)
            ForEach(text.details, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).wraps() }
        }
        .watchCard(tint: Color.blue.opacity(0.35))
    }
}

/// Every leg of a connection, with platform, where to board and the exit.
private struct LegList: View {
    let journey: Journey
    let hints: [Int: String]
    let exits: [Int: String]

    var body: some View {
        ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
            if leg.isTransit {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        LineBadge(line: leg.line, compact: true)
                        Text(leg.direction ?? "").font(.caption).foregroundStyle(.secondary).wraps()
                    }
                    if leg.cancelled { Text("Cancelled").font(.caption.bold()).foregroundStyle(.red) }
                    stop(leg.origin.name, leg.departure ?? leg.plannedDeparture, leg.departureDelay)
                    ForEach([leg.departurePlatform.map { "Platform \($0)" }, hints[index]].compactMap { $0 }, id: \.self) {
                        Text($0).font(.caption2).foregroundStyle(.secondary).wraps()
                    }
                    stop(leg.destination.name, leg.arrival ?? leg.plannedArrival, leg.arrivalDelay)
                    if let exit = exits[index] { Text("Exit: \(exit)").font(.caption2).foregroundStyle(.secondary).wraps() }
                }
                .watchCard()
            } else if leg.walking, (leg.distance ?? 0) > 0 {
                Label("\(leg.distance ?? 0) m on foot", systemImage: "figure.walk")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
            }
        }
    }

    private func stop(_ name: String, _ time: Date?, _ delay: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(Format.time(time)).font(.subheadline.weight(.bold)).monospacedDigit()
                DelayText(seconds: delay)
            }
            Text(name).font(.caption).wraps()
        }
    }
}

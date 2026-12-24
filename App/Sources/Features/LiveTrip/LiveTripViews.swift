import SwiftUI
import TransitKit

/// Shown on a connection the app is following.
struct LiveTripBanner: View {
    @Environment(LiveTripStore.self) private var liveTrip

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .foregroundStyle(.green)
                .symbolEffect(.pulse)
            VStack(alignment: .leading, spacing: 1) {
                Text("Following this trip").font(.subheadline.weight(.bold))
                Text(LiveTripStore.alertsOn
                     ? "You'll get \"leave now\" and \"next stop\" alerts, and news of delays."
                     : "Alerts are off in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Stop") { liveTrip.stop() }
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("stopLiveTrip")
        }
        .padding(12)
        .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("liveTripBanner")
    }
}

/// The trip under way, on Today: the same view as on the lock screen.
struct LiveTripCard: View {
    @Environment(LiveTripStore.self) private var liveTrip
    @Environment(WalkingStore.self) private var walking
    @Environment(\.bvgClient) private var client

    var body: some View {
        if liveTrip.isActive {
            VStack(alignment: .leading, spacing: 0) {
                if let journey = liveTrip.journey {
                    NavigationLink {
                        JourneyDetailView(journey: journey)
                    } label: {
                        TimelineView(.periodic(from: .now, by: 15)) { context in
                            TripLockScreenView(
                                destination: liveTrip.destination ?? "",
                                state: .init(journey: journey, speed: walking.speed, hints: liveTrip.hints, exits: liveTrip.exits),
                                now: context.date
                            )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack {
                        ProgressView()
                        Text("Loading your trip to \(liveTrip.destination ?? "")…").font(.subheadline)
                    }
                    .padding(14)
                }
                Divider().padding(.horizontal, 14)
                HStack {
                    if let updated = liveTrip.updated {
                        Text("Updated \(Format.time(updated))")
                    }
                    if let error = liveTrip.error {
                        Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Stop following") { liveTrip.stop() }
                        .accessibilityIdentifier("stopLiveTrip")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .glassPanel(cornerRadius: 28, tint: Color.green.opacity(0.1))
            .accessibilityIdentifier("liveTripCard")
            .task {
                // Delays grow while you look at it.
                while !Task.isCancelled {
                    await liveTrip.refreshIfStale(client: client, speed: walking.speed)
                    try? await Task.sleep(for: .seconds(60))
                }
            }
        }
    }
}

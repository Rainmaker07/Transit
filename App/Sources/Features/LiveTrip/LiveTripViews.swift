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
            ShareLiveButton()
                .font(.caption.weight(.semibold))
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
                    Spacer()
                    ShareLiveButton()
                    Button("Stop following") { liveTrip.stop() }
                        .accessibilityIdentifier("stopLiveTrip")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                // On a line of its own: beside the buttons it was squeezed into a narrow column.
                if let error = liveTrip.error {
                    Text(error).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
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

/// "Share live": a link on which someone else follows the trip.
struct ShareLiveButton: View {
    @Environment(LiveTripStore.self) private var liveTrip
    @State private var showing = false

    var body: some View {
        Button(liveTrip.shareURL == nil ? "Share live" : "Sharing") { showing = true }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("shareLive")
            .sheet(isPresented: $showing) { ShareLiveView() }
    }
}

struct ShareLiveView: View {
    @Environment(LiveTripStore.self) private var liveTrip
    @Environment(PushStore.self) private var push
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Your lines and stops, with times and delays", systemImage: "eye")
                    Label("Not your address and not your position", systemImage: "eye.slash")
                    Label("The page ends when you arrive or stop following", systemImage: "timer")
                } header: {
                    Text("Anyone with the link sees")
                }
                Section {
                    if let url = liveTrip.shareURL {
                        ShareLink(item: url) {
                            Label("Send the link", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("sendShareLink")
                        Button("Stop sharing", role: .destructive) { liveTrip.stopSharing() }
                    } else if push.canShareTrips {
                        Button {
                            working = true
                            error = nil
                            Task {
                                do { try await liveTrip.startSharing() } catch { self.error = error.localizedDescription }
                                working = false
                            }
                        } label: {
                            HStack {
                                Label("Create a link", systemImage: "link")
                                if working { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(working)
                        .accessibilityIdentifier("createShareLink")
                    } else {
                        Text(push.isActive
                             ? "Your push server is older than live sharing. Update it, then open Settings, Advanced, Push notifications and tap \"Save and connect\"."
                             : "Live sharing needs your push server: turn it on under Settings, Advanced, Push notifications.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle("Share live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

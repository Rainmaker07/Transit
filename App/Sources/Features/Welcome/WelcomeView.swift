import SwiftUI
import TransitKit

/// Whether the welcome still has to be shown.
enum Welcome {
    static let doneKey = "welcomeDone"

    /// Shown once, on a new install. Whoever used Flink before it existed doesn't get it out of the blue.
    static func settle() {
        let defaults = UserDefaults.standard
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-welcome") { defaults.set(false, forKey: doneKey); return }
        if arguments.contains("-skipWelcome") { defaults.set(true, forKey: doneKey); return }
        #endif
        guard defaults.object(forKey: doneKey) == nil else { return }
        let used = ["savedHome", "savedWork", "recentPlaces", "commutePlans"].contains { defaults.data(forKey: $0) != nil }
        if used { defaults.set(true, forKey: doneKey) }
    }
}

/// Three short steps on a new phone: where you are, where you live and work, and notifications. Each can be skipped.
struct WelcomeView: View {
    let done: () -> Void

    @Environment(LocationProvider.self) private var location
    @Environment(SavedPlaces.self) private var saved
    @State private var step = 0
    @State private var editing: PlacesView.Editing?
    /// nil until the user has answered.
    @State private var mayNotify: Bool?

    private static let steps = 3

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<Self.steps, id: \.self) { index in
                        Capsule()
                            .fill(index <= step ? Color.blue : Color.gray.opacity(0.3))
                            .frame(width: index == step ? 24 : 8, height: 8)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Step \(step + 1) of \(Self.steps)")
                Spacer()
                Button("Skip") { done() }
                    .accessibilityIdentifier("welcomeSkip")
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch step {
                    case 0: locationStep
                    case 1: placesStep
                    default: notificationStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            Button {
                if step + 1 < Self.steps { withAnimation { step += 1 } } else { done() }
            } label: {
                Text(step + 1 < Self.steps ? "Continue" : "Start using Flink")
                    .bold()
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .contentShape(Capsule())
                    .glassCapsule(tint: .blue)
            }
            .buttonStyle(.plain)
            .padding(24)
            .accessibilityIdentifier("welcomeNext")
        }
        .background(GlassBackdrop())
        .sheet(item: $editing) { which in
            PlaceSearchView(title: which == .home ? "Home" : "Work", offerCurrentLocation: false) { place in
                if which == .home { saved.setHome(place) } else { saved.setWork(place) }
            }
        }
        .task { if await CommuteStore.mayNotify() { mayNotify = true } }
    }

    // MARK: Steps

    @ViewBuilder private var locationStep: some View {
        AppIconBadge(size: 76)
        title("Welcome to Flink", "Berlin's trains, trams and buses, with where to board for the right exit.")
        point("location.fill", "Your location", "To show stops near you and plan trips from where you are. Flink sends it only to the timetable when you search, and roughly to the weather service.")
        choice(location.isAuthorized, off: location.isDenied, given: "Location allowed", refused: "Location is off. You can allow it later in the Settings app.",
               ask: "Allow location", id: "welcomeLocation") { location.request() }
    }

    @ViewBuilder private var placesStep: some View {
        title("Home and Work", "Then a trip there is one tap away, and Today shows your next train by itself.")
        placeRow("Home", icon: "house.fill", color: .blue, place: saved.home, which: .home)
        placeRow("Work", icon: "briefcase.fill", color: .indigo, place: saved.work, which: .work)
        Text("They stay on your devices. You can change them any time under Settings, Home, work and commute.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var notificationStep: some View {
        title("Told in time", "Tick \"I took this\" on a connection and Flink follows it for you.")
        point("figure.walk.departure", "When to leave and get off", "A nudge when it's time to go, and before your stop.")
        point("exclamationmark.triangle.fill", "When something changes", "Delays, cancellations, and changes you would miss.")
        choice(mayNotify == true, off: mayNotify == false, given: "Notifications allowed",
               refused: "Notifications are off. You can allow them later in the Settings app.",
               ask: "Allow notifications", id: "welcomeNotifications") {
            Task { mayNotify = await CommuteStore.requestPermission() }
        }
    }

    // MARK: Pieces

    private func title(_ text: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.largeTitle.weight(.heavy))
            Text(subtitle).font(.title3).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func point(_ icon: String, _ heading: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(.blue).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(heading).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func choice(_ given: Bool, off: Bool, given done: String, refused: String, ask: String, id: String,
                                     action: @escaping () -> Void) -> some View {
        if given {
            Label(done, systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
        } else if off {
            Label(refused, systemImage: "xmark.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Button(ask, action: action)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier(id)
        }
    }

    private func placeRow(_ name: String, icon: String, color: Color, place: Place?, which: PlacesView.Editing) -> some View {
        Button { editing = which } label: {
            HStack(spacing: 12) {
                PlaceIcon(systemName: icon, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.headline).foregroundStyle(.primary)
                    Text(place?.name ?? "Set address").font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: place == nil ? "plus.circle" : "checkmark.circle.fill")
                    .foregroundStyle(place == nil ? Color.blue : Color.green)
            }
            .padding(14)
            .glassPanel(cornerRadius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("welcome\(name)")
    }
}

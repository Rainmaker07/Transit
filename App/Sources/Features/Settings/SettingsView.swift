import SwiftUI
import TransitKit

/// App version, and the pages with the preferences.
struct SettingsView: View {
    @AppStorage(Welcome.doneKey) private var welcomed = false

    private let info = InstallInfo.current

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        AppIconBadge()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Flink").font(.title2.bold())
                            Text("Version \(info.version) (\(info.build))")
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("appVersion")
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    NavigationLink {
                        PlacesView()
                    } label: {
                        Label("Home, work and commute", systemImage: "house")
                    }
                    .accessibilityIdentifier("placesLink")
                }

                Section {
                    NavigationLink {
                        TravelSettingsView()
                    } label: {
                        Label("Travel", systemImage: "figure.walk")
                    }
                    .accessibilityIdentifier("travelLink")
                    NavigationLink {
                        AlertsSettingsView()
                    } label: {
                        Label("Alerts", systemImage: "bell")
                    }
                    .accessibilityIdentifier("alertsLink")
                    NavigationLink {
                        AppearanceSettingsView()
                    } label: {
                        Label("Appearance", systemImage: "circle.lefthalf.filled")
                    }
                    .accessibilityIdentifier("appearanceLink")
                    NavigationLink {
                        DataSettingsView()
                    } label: {
                        Label("Data", systemImage: "externaldrive")
                    }
                    .accessibilityIdentifier("dataLink")
                    NavigationLink {
                        AdvancedSettingsView()
                    } label: {
                        Label("Advanced", systemImage: "gearshape.2")
                    }
                    .accessibilityIdentifier("advancedLink")
                }

                Section {
                    NavigationLink {
                        CreditsView()
                    } label: {
                        Label("Credits", systemImage: "heart.text.square")
                    }
                    .accessibilityIdentifier("creditsLink")
                    Button {
                        welcomed = false
                    } label: {
                        Label("Show the welcome again", systemImage: "hand.wave")
                    }
                    .accessibilityIdentifier("welcomeAgain")
                }
            }
            .navigationTitle("Settings")
        }
    }
}

struct ExpiryText: View {
    let daysLeft: Int

    var body: some View {
        Group {
            switch daysLeft {
            case ..<0: Text("Expired")
            case 0: Text("Today")
            case 1: Text("Tomorrow")
            default: Text("In \(daysLeft) days")
            }
        }
        .fontWeight(daysLeft <= 2 ? .semibold : .regular)
        .foregroundStyle(daysLeft <= 1 ? Color.red : daysLeft <= 2 ? Color.orange : Color.secondary)
    }
}

/// The app icon's motif, drawn in SwiftUI: three train cars with the middle one lit.
struct AppIconBadge: View {
    var size: CGFloat = 60

    var body: some View {
        let unit = size / 180
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: 0x0A84FF), Color(hex: 0x5E5CE6)], startPoint: .top, endPoint: .bottom))
            .overlay {
                HStack(spacing: 6 * unit) {
                    ForEach(0..<3) { i in
                        RoundedRectangle(cornerRadius: 9 * unit, style: .continuous)
                            .fill(.white.opacity(i == 1 ? 1 : 0.35))
                            .frame(width: 44 * unit, height: 32 * unit)
                    }
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A reminder on the Today screen when the install is about to stop working.
struct ReinstallBanner: View {
    var body: some View {
        if let profile = InstallInfo.current.profile, profile.daysLeft() <= 2 {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("Reinstall").bold()
                        ExpiryText(daysLeft: profile.daysLeft())
                    }
                    Text("Press Run in Xcode with your iPhone connected.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .glassPanel(cornerRadius: 22)
        }
    }
}

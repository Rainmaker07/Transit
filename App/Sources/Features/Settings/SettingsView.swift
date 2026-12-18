import SwiftUI
import TransitKit

/// App version, when an Xcode install has to be renewed, and a few preferences.
struct SettingsView: View {
    @Environment(ExitStore.self) private var exits
    @Environment(WalkingStore.self) private var walking
    @Environment(CommuteStore.self) private var commute
    @Environment(SavedPlaces.self) private var saved
    @Environment(LiftStatusStore.self) private var lifts
    @State private var calibrating = false
    @AppStorage("vbbOnly") private var vbbOnly = true
    @AppStorage(ReinstallReminder.enabledKey) private var reminder = false
    @AppStorage("liveTripAlerts") private var liveTripAlerts = true
    @AppStorage("liveActivity") private var liveActivity = true
    @AppStorage(LeaveNowActivity.settingKey) private var leaveNowActivity = true
    @AppStorage(LineAlerts.settingKey) private var disruptionAlerts = true
    @AppStorage("describeRoadSide") private var describeRoadSide = false
    @AppStorage(TimeStyle.key) private var scheduledTimes = true
    @AppStorage(WeatherStore.enabledKey) private var weatherHints = true
    @AppStorage(WeatherKitSource.key) private var appleWeather = true
    @AppStorage(WeatherStore.winterKey) private var winterHints = true
    @AppStorage(WeatherStore.winterStrengthKey) private var winterStrength = "normal"
    @AppStorage(WeatherStore.precisionKey) private var weatherPrecision = LocationPrecision.default.rawValue
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    @AppStorage(NavigationApp.key) private var navigationApp = NavigationApp.apple.rawValue
    @AppStorage("lastTrainReminder") private var lastTrainReminder = true
    @AppStorage("hasDeutschlandticket") private var hasDeutschlandticket = false
    @State private var notificationsDenied = false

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

                commuteSection

                installSection

                Section {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("appearancePicker")
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("System follows iOS. Choose Dark or Light to keep Flink in one look.")
                }

                Section {
                    Toggle("VBB ticket only", isOn: $vbbOnly)
                    Toggle("I have a Deutschlandticket", isOn: $hasDeutschlandticket)
                } header: {
                    Text("Trips")
                } footer: {
                    Text("VBB ticket only leaves out ICE, IC and other long-distance trains. With a Deutschlandticket, connections say whether it covers them instead of a fare.")
                }

                Section {
                    Toggle("Alerts for trips I take", isOn: $liveTripAlerts)
                        .accessibilityIdentifier("liveTripAlertsToggle")
                    Toggle("Live Activity on the lock screen", isOn: $liveActivity)
                    Toggle("Remind me of the last train home", isOn: $lastTrainReminder)
                    NavigationLink {
                        GlancePreviewView()
                    } label: {
                        Label("Widgets and lock screen", systemImage: "rectangle.3.group")
                    }
                    .accessibilityIdentifier("glanceLink")
                    NavigationLink {
                        PushSettingsView()
                    } label: {
                        LabeledContent {
                            Text(PushStore.shared.enabled ? PushStore.shared.isActive ? "On" : "Set up" : "Off")
                        } label: {
                            Label("Push notifications", systemImage: "bell.badge")
                        }
                    }
                    .accessibilityIdentifier("pushLink")
                } header: {
                    Text("Live trips")
                } footer: {
                    Text("Tick \"I took this\" on a connection before it leaves and Flink follows it: \"leave now\" and \"next stop\" alerts, news of delays and cancellations, and the trip on your lock screen. In the evening, Today shows the last train home.")
                }

                walkingSection
                weatherSection

                Section {
                    NavigationLink {
                        ExitsView()
                    } label: {
                        LabeledContent {
                            if !exits.fixSuggestions.isEmpty {
                                Text("\(exits.fixSuggestions.count) to fix").foregroundStyle(.green)
                            }
                        } label: {
                            Label("Exits by platform", systemImage: "figure.walk.departure")
                        }
                    }
                    .accessibilityIdentifier("exitsLink")
                    NavigationLink {
                        DBKeysView()
                    } label: {
                        LabeledContent {
                            Text(lifts.isConfigured ? "On" : "Off")
                        } label: {
                            Label("Live lift status", systemImage: "arrow.up.arrow.down.square")
                        }
                    }
                    .accessibilityIdentifier("liftStatusLink")
                    NavigationLink {
                        BrokenLiftsView()
                    } label: {
                        Label("Broken lifts and escalators", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    }
                    .accessibilityIdentifier("brokenLiftsLink")
                    LabeledContent("Platforms", value: "\(exits.bundled.count)")
                    if let date = exits.generatedAt {
                        LabeledContent("Updated", value: date.formatted(date: .abbreviated, time: .omitted))
                    }
                } header: {
                    Text("Platform exits")
                } footer: {
                    Text("Where each exit leaves the platform. Trips use it to tell you where to board. Correct a platform or add your own here.")
                }

                Section {
                    NavigationLink {
                        CloudSyncView()
                    } label: {
                        LabeledContent {
                            Text(CloudSync.shared.isEnabled ? "On" : "Off")
                        } label: {
                            Label("iCloud sync", systemImage: "icloud")
                        }
                    }
                    .accessibilityIdentifier("icloudLink")
                } footer: {
                    Text("Keep your trips, calendar and settings the same on all your devices.")
                }

                Section {
                    NavigationLink {
                        BackupView()
                    } label: {
                        LabeledContent {
                            Text(BackupService.lastBackup.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Never")
                        } label: {
                            Label("Backup", systemImage: "externaldrive.badge.checkmark")
                        }
                    }
                    .accessibilityIdentifier("backupLink")
                } footer: {
                    Text("Save your trips, calendar and settings to a file, e.g. before reinstalling Flink.")
                }

                Section {
                    NavigationLink {
                        RequestTimingsView()
                    } label: {
                        Label("Timetable speed", systemImage: "stopwatch")
                    }
                    .accessibilityIdentifier("timingsLink")
                } footer: {
                    Text("How long the latest searches took, to tell a slow timetable service from a slow app.")
                }

                Section {
                    NavigationLink {
                        CrashReportsView()
                    } label: {
                        Label("Crash reports", systemImage: "ladybug")
                    }
                    .accessibilityIdentifier("crashReportsLink")
                } footer: {
                    Text("If Flink crashes, iOS keeps a technical report on your phone. You can share it with the developer from here.")
                }

                Section {
                    NavigationLink {
                        CreditsView()
                    } label: {
                        Label("Credits", systemImage: "heart.text.square")
                    }
                    .accessibilityIdentifier("creditsLink")
                    Link(destination: URL(string: "https://github.com/Rainmaker07/transit")!) {
                        Label("Source code", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
            }
            .navigationTitle("Settings")
            // On the list, not the section: a sheet on a section inside a List never opens.
            .sheet(isPresented: $calibrating) { WalkCalibrationView() }
            .alert("Notifications are off", isPresented: $notificationsDenied) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow notifications for Flink in the Settings app to get the reminder.")
            }
        }
    }

    private var commuteSection: some View {
        Section {
            ForEach(commute.plans) { plan in
                NavigationLink {
                    CommuteEditorView(plan: plan)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.name)
                        Text(CommuteText.schedule(plan))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            NavigationLink {
                CommuteEditorView(plan: nil, defaultFrom: saved.home, defaultTo: saved.work)
            } label: {
                Label("Add a trip", systemImage: "plus.circle")
            }
            .accessibilityIdentifier("addCommute")
            Toggle(isOn: $leaveNowActivity) {
                Label("Leave-now countdown on the lock screen", systemImage: "timer")
            }
            .accessibilityIdentifier("leaveNowToggle")
            Toggle(isOn: $disruptionAlerts) {
                Label("Disruptions on lines I often take", systemImage: "exclamationmark.triangle")
            }
            .accessibilityIdentifier("lineAlertsToggle")
        } header: {
            Text("Your commute")
        } footer: {
            Text("Your work schedule and the connection you take. Flink shows when to leave and warns you about delays and disruptions. The countdown starts an hour before you need to leave, once Flink has been opened. Disruption alerts watch the lines you rode most in the last two months.")
        }
    }

    private var weatherSection: some View {
        Section {
            Toggle(isOn: $weatherHints) {
                Label("Rain hints", systemImage: "cloud.rain")
            }
            .accessibilityIdentifier("weatherToggle")
            if weatherHints {
                Toggle(isOn: $winterHints) {
                    Label("Ice and snow warnings", systemImage: "snowflake")
                }
                .accessibilityIdentifier("winterToggle")
                if winterHints {
                    Picker(selection: $winterStrength) {
                        Text("Don't slow my walks").tag("off")
                        Text("A little slower").tag("light")
                        Text("Slower (default)").tag("normal")
                        Text("Much slower").tag("strong")
                    } label: {
                        Label("Walking on ice and snow", systemImage: "figure.walk")
                    }
                    .accessibilityIdentifier("winterStrength")
                }
                Toggle(isOn: $appleWeather) {
                    Label("Apple Weather for rain", systemImage: "apple.logo")
                }
                .accessibilityIdentifier("appleWeatherToggle")
                Picker(selection: $weatherPrecision) {
                    ForEach(LocationPrecision.allCases) { Text($0.displayName).tag($0.rawValue) }
                } label: {
                    Label("Position sent", systemImage: "location.viewfinder")
                }
                .accessibilityIdentifier("weatherPrecision")
            }
        } header: {
            Text("Weather")
        } footer: {
            Text("With Apple Weather on, the rain forecast for the next hour comes from Apple Weather (WeatherKit), when this install is allowed to use it; otherwise, and for the ground, from Open-Meteo. Flink asks Open-Meteo, a free weather service using German Weather Service data, whether it will rain where you walk, and whether the ground is likely icy or snowy (a guess from temperatures, rain and snow), and asks Bright Sky for the German Weather Service's ice and snow warnings. On ice and snow, walks take longer: about 25% on ice, 12% for possible black ice, 2% per cm of snow, scaled by the setting above. Only the position goes along, no name or other detail, moved to the middle of a square of the size you choose: about 250 m is the default, exact sends your position as it is, about 1 km gives away the least.")
        }
    }

    private var walkingSection: some View {
        @Bindable var walking = walking
        return Section {
            HStack(spacing: 8) {
                ForEach([("Slow", WalkingSpeed.slow), ("Normal", .normal), ("Fast", .fast)], id: \.0) { name, speed in
                    Button(name) { walking.speed = speed }
                        .buttonStyle(.bordered)
                        .tint(abs(walking.speed.kmh - speed.kmh) < 0.05 ? .blue : .gray)
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderless)
            Stepper(value: Binding(
                get: { (walking.speed.kmh * 10).rounded() / 10 },
                set: { walking.speed = WalkingSpeed(kmh: $0) }
            ), in: WalkingSpeed.range, step: 0.1) {
                LabeledContent("Speed", value: walking.speed.label)
                    .accessibilityIdentifier("walkingSpeed")
            }
            Button {
                calibrating = true
            } label: {
                Label("Set it from a walk I timed", systemImage: "stopwatch")
            }
            .accessibilityIdentifier("calibrateWalk")
            Picker(selection: $walking.maxWalkToStop) {
                ForEach(WalkingStore.maxWalkChoices, id: \.self) { metres in
                    Text(WalkingStore.label(metres: metres)).tag(metres)
                }
            } label: {
                Label("Walk to the first stop", systemImage: "figure.walk")
            }
            .accessibilityIdentifier("maxWalkPicker")
            Picker(selection: $navigationApp) {
                ForEach(NavigationApp.allCases) { Text($0.name).tag($0.rawValue) }
            } label: {
                Label("Walking directions in", systemImage: "map")
            }
            .accessibilityIdentifier("navigationAppPicker")
            Toggle(isOn: $describeRoadSide) {
                Label("Say which side of the road the bus leaves from", systemImage: "arrow.left.arrow.right")
            }
            .accessibilityIdentifier("roadSideToggle")
            Toggle(isOn: $scheduledTimes) {
                Label("Show scheduled times in a connection", systemImage: "clock")
            }
            .accessibilityIdentifier("scheduledTimesToggle")
        } header: {
            Text("Walking")
        } footer: {
            Text("Walks and changes in connections are timed at your speed. Open a walk in a connection and enter how long it took you, and Flink works your pace out. When an address has no stop close by, Flink walks you to the nearest stop up to the distance you choose.")
        }
    }

    @ViewBuilder
    private var installSection: some View {
        if let profile = info.profile {
            Section {
                LabeledContent("Works until") {
                    Text(profile.expires.formatted(date: .abbreviated, time: .shortened))
                        .accessibilityIdentifier("installExpiry")
                }
                LabeledContent("Reinstall") {
                    ExpiryText(daysLeft: profile.daysLeft())
                }
                LabeledContent("Signed with", value: profile.isFreeAccount ? "Free Apple ID" : "Developer account")
                if let installed = info.installed {
                    LabeledContent("Installed", value: installed.formatted(date: .abbreviated, time: .shortened))
                }
                Toggle("Remind me the day before", isOn: Binding(
                    get: { reminder },
                    set: { on in
                        if on {
                            Task {
                                let granted = await ReinstallReminder.enable()
                                reminder = granted
                                notificationsDenied = !granted
                            }
                        } else {
                            ReinstallReminder.disable()
                            reminder = false
                        }
                    }
                ))
            } header: {
                Text("Install")
            } footer: {
                Text(profile.isFreeAccount
                     ? "Apps installed with a free Apple ID stop opening after 7 days. To renew, connect your iPhone, open Transit.xcodeproj in Xcode and press Run. Your trips and settings are kept."
                     : "Apps installed with a developer account stop opening after a year. To renew, connect your iPhone, open Transit.xcodeproj in Xcode and press Run. Your trips and settings are kept.")
            }
        } else {
            Section {
                LabeledContent("Reinstall", value: "Not needed")
                    .accessibilityIdentifier("installExpiry")
            } header: {
                Text("Install")
            } footer: {
                Text("This build has no expiry date: it runs in the simulator or came from TestFlight or the App Store.")
            }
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

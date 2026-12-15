import SwiftUI

/// Turns iCloud sync on and shows how it is doing.
struct CloudSyncView: View {
    @Bindable private var sync = CloudSync.shared

    var body: some View {
        List {
            Section {
                Toggle("Sync with iCloud", isOn: $sync.isEnabled)
                    .disabled(!CloudSync.isAvailable)
                    .accessibilityIdentifier("icloudToggle")
            } footer: {
                if !CloudSync.isAvailable {
                    Text("iCloud sync works in TestFlight and App Store builds of Flink, not in builds installed from Xcode.")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Uses your private iCloud storage. Nobody else, including the developer, can see it.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if sync.isEnabled {
                Section("Status") {
                    LabeledContent("State") { statusText }
                    if let date = sync.lastSynced {
                        LabeledContent("Last synced", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if sync.syncedItems > 0 {
                        LabeledContent("Trips, events and labels", value: "\(sync.syncedItems)")
                    }
                    Button("Sync now") { sync.requestSync() }
                        .disabled(sync.state == .syncing)
                }
            }

            Section {
                row("Trips you took", "Taken trips and their delays")
                row("Calendar", "Events, custom labels and shift templates")
                row("Settings", "Routing, walking, weather, alerts and appearance")
                row("Places", "Home, work and your commute trips")
            } header: {
                Text("What is synced")
            } footer: {
                Text("Your API keys and tokens stay in this device's Keychain and are never synced. Where two devices changed the same thing, the newer change wins. Turning sync off keeps everything on this device and leaves iCloud as it is.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle("iCloud sync")
    }

    @ViewBuilder private var statusText: some View {
        switch sync.state {
        case .off: Text("Off")
        case .idle: Text("Up to date")
        case .syncing: Text("Syncing…")
        case .signedOut: Text("Not signed in to iCloud").foregroundStyle(.orange)
        case .failed(let message):
            Text(message)
                .foregroundStyle(.red)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

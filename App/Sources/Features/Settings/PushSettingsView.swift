import SwiftUI
import TransitKit

/// Push notifications through your own Flink push server, ready for when the app is signed with a
/// paid Apple developer account.
struct PushSettingsView: View {
    @Environment(PushStore.self) private var push
    @State private var secret = ""
    @State private var testResult: String?
    @State private var testing = false
    @State private var connecting = false

    var body: some View {
        @Bindable var push = push
        Form {
            Section {
                Toggle("Use push notifications", isOn: $push.enabled)
                    .accessibilityIdentifier("pushToggle")
                if push.enabled {
                    LabeledContent("Status") {
                        Text(push.status.text)
                            .foregroundStyle(statusColor)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("pushStatus")
                }
            } footer: {
                Text("With push, a small server follows your ticked trips and commute and tells you about delays and cancellations on time, even when Flink hasn't run for a while. Without it, Flink checks when iOS lets it.")
            }

            Section {
                TextField("https://push.example.org", text: $push.serverAddress)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("pushServer")
                SecureField("Shared secret (optional)", text: $secret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    push.secret = secret
                    connecting = true
                    testResult = nil
                    Task {
                        await push.sendDevice()
                        connecting = false
                        testResult = push.isActive ? "Saved. The server knows this phone now." : push.status.text
                    }
                } label: {
                    HStack {
                        Text("Save and connect")
                        if connecting { Spacer(); ProgressView() }
                    }
                }
                .disabled(PushProtocol.baseURL(push.serverAddress) == nil || push.deviceToken == nil)
                if push.isActive {
                    Button {
                        testing = true
                        Task {
                            testResult = await push.sendTest()
                            testing = false
                        }
                    } label: {
                        if testing { ProgressView() } else { Text("Send a test notification") }
                    }
                }
                if let testResult {
                    Text(testResult).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Your push server")
            } footer: {
                Text("Run the Flink push server from the project's server folder with your Apple push key. The secret stays in the Keychain on this device and goes only to your server.")
            }

            Section("What you need") {
                step(1, "A paid Apple developer account (99 € a year). Free accounts can't receive push notifications.")
                step(2, "In Xcode, add the Push Notifications capability to the Transit target, then install Flink again.")
                step(3, "Create an APNs key in your developer account and start the push server with it (server/README.md).")
                step(4, "Enter the server's address here and turn push on.")
            }
        }
        .navigationTitle("Push notifications")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { secret = push.secret }
    }

    private var statusColor: Color {
        switch push.status {
        case .active: return .green
        case .failed: return .orange
        default: return .secondary
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.footnote.bold()).frame(width: 22, height: 22).background(.blue.opacity(0.15), in: Circle())
            Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
        }
    }
}

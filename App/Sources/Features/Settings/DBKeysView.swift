import SwiftUI
import TransitKit

/// Enter the Deutsche Bahn API keys for live lift and escalator status. Kept in the Keychain on
/// this iPhone only.
struct DBKeysView: View {
    @Environment(LiftStatusStore.self) private var lifts
    @State private var clientId = ""
    @State private var apiKey = ""
    @State private var testing = false
    @State private var result: String?
    @State private var works = false

    var body: some View {
        Form {
            Section {
                if lifts.isConfigured {
                    Label("Live lift status is on", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("dbKeysActive")
                } else {
                    Label("Not set up", systemImage: "circle.dashed").foregroundStyle(.secondary)
                }
            } footer: {
                Text("With these keys, the boarding advice tells you when the lift or escalator at your exit is out of order, live from Deutsche Bahn. This covers S-Bahn and regional train stations; U-Bahn lifts come from the BVG notices in the timetable.")
            }

            Section {
                SecureField("Client ID", text: $clientId)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("dbClientId")
                SecureField("API Key", text: $apiKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("dbApiKey")
                Button {
                    Task { await saveAndTest() }
                } label: {
                    HStack {
                        Text(lifts.isConfigured ? "Replace and test" : "Save and test")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(!DBCredentials(clientId: clientId, apiKey: apiKey).isComplete || testing)
                .accessibilityIdentifier("dbSaveKeys")
                if let result {
                    Label(result, systemImage: works ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(works ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Your keys")
            } footer: {
                Text("Stored in the iPhone's Keychain, only on this device. They are sent only to Deutsche Bahn's API, never anywhere else.")
            }

            Section("How to get the keys") {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "Open the Deutsche Bahn API Marketplace and create a free account.")
                    step(2, "Find the API \"FaSta – Station Facilities Status\".")
                    step(3, "Create an application (any name, e.g. Flink) and subscribe it to FaSta with the free plan.")
                    step(4, "Open the application: copy its Client ID and API Key here.")
                }
                .padding(.vertical, 4)
                Link(destination: URL(string: "https://developers.deutschebahn.com/db-api-marketplace/apis/")!) {
                    Label("Open the DB API Marketplace", systemImage: "safari")
                }
            }

            if lifts.isConfigured {
                Section {
                    Button("Remove keys", role: .destructive) {
                        lifts.remove()
                        clientId = ""
                        apiKey = ""
                        result = nil
                    }
                }
            }
        }
        .navigationTitle("Lift status")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.blue, in: Circle())
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveAndTest() async {
        let keys = DBCredentials(clientId: clientId, apiKey: apiKey)
        testing = true
        defer { testing = false }
        if let problem = await LiftStatusStore.test(keys) {
            // Keys that are refused aren't saved; anything else (no lifts listed, no network) is.
            if problem.contains("didn't accept") {
                works = false
                result = problem
                return
            }
            lifts.save(keys)
            works = false
            result = "Saved. \(problem)"
        } else {
            lifts.save(keys)
            works = true
            result = "Saved. Deutsche Bahn answered: live lift status is on."
        }
        clientId = ""
        apiKey = ""
    }
}

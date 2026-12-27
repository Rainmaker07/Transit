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
    @State private var cloudToken = ""
    @State private var cloudTesting = false
    @State private var cloudResult: String?
    @State private var cloudWorks = false

    var body: some View {
        Form {
            Section {
                if lifts.hasDBKeys {
                    Label("Live lift status is on", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("dbKeysActive")
                    if lifts.usesBuiltInDB {
                        Text("The keys came with this build. Nothing to set up.").foregroundStyle(.secondary)
                    }
                } else {
                    Label("Not set up", systemImage: "circle.dashed").foregroundStyle(.secondary)
                }
            } footer: {
                Text("With these keys, the boarding advice tells you when the lift or escalator at your exit is out of order, live from Deutsche Bahn. This covers S-Bahn and regional train stations. For U-Bahn and other stations, add an accessibility.cloud token below.")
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
                        Text(lifts.hasDBKeys ? "Replace and test" : "Save and test")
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

            Section {
                if lifts.hasCloudToken {
                    Label("accessibility.cloud is on", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("cloudActive")
                    if lifts.usesBuiltInCloud {
                        Text("The token came with this build. Nothing to set up.").foregroundStyle(.secondary)
                    }
                }
                SecureField("App token", text: $cloudToken)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("cloudToken")
                Button {
                    Task { await saveCloud() }
                } label: {
                    HStack {
                        Text(lifts.hasCloudToken ? "Replace and test" : "Save and test")
                        if cloudTesting { Spacer(); ProgressView() }
                    }
                }
                .disabled(cloudToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || cloudTesting)
                .accessibilityIdentifier("cloudSave")
                if let cloudResult {
                    Label(cloudResult, systemImage: cloudWorks ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(cloudWorks ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Link(destination: URL(string: "https://www.accessibility.cloud/")!) {
                    Label("Get a free token at accessibility.cloud", systemImage: "safari")
                }
                if lifts.hasCloudToken, !lifts.usesBuiltInCloud {
                    Button("Remove token", role: .destructive) {
                        lifts.removeCloud()
                        cloudToken = ""
                        cloudResult = nil
                    }
                }
            } header: {
                Text("accessibility.cloud (all stations)")
            } footer: {
                Text("Covers lifts and escalators beyond Deutsche Bahn stations, U-Bahn included, where the service has data. Create a free account, add an app, and copy its app token here. The token stays in the Keychain on this iPhone and is sent only to accessibility.cloud.")
            }

            if lifts.hasDBKeys, !lifts.usesBuiltInDB {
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

    private func saveCloud() async {
        cloudTesting = true
        defer { cloudTesting = false }
        let token = cloudToken
        if let problem = await LiftStatusStore.testCloud(token) {
            if problem.contains("didn't accept") {
                cloudWorks = false
                cloudResult = problem
                return
            }
            lifts.saveCloud(token: token)
            cloudWorks = false
            cloudResult = "Saved. \(problem)"
        } else {
            lifts.saveCloud(token: token)
            cloudWorks = true
            cloudResult = "Saved. accessibility.cloud answered: lift and escalator status is on."
        }
        cloudToken = ""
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

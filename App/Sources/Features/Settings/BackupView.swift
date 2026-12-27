import SwiftUI
import TransitKit
import UniformTypeIdentifiers

/// Saving everything to a file, and reading it back.
enum BackupService {
    static let lastBackupKey = "lastBackupAt"

    private static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static func make() throws -> AppBackup {
        var prefs = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        prefs[lastBackupKey] = nil
        // iCloud sync state belongs to this device; a restore must not switch it on or confuse it.
        for key in [CloudSync.enabledKey, CloudSync.lastKey, "sync.prefs", "pushConfirmed", "pushAbilities"] { prefs[key] = nil }
        var files: [String: Data] = [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: supportDirectory.path)) ?? []
        for name in names where name.hasSuffix(".json") {
            if let data = try? Data(contentsOf: supportDirectory.appendingPathComponent(name)) { files[name] = data }
        }
        return try AppBackup(preferences: prefs, files: files)
    }

    /// Not .json, so it doesn't end up in a backup itself.
    private static var pendingURL: URL { supportDirectory.appendingPathComponent("pending_restore.dat") }

    /// Keeps the backup to be restored at the next launch. Written over the current data right away,
    /// the running app would soon save its own data over it again.
    static func restoreAtNextLaunch(_ backup: AppBackup) throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try backup.encoded().write(to: pendingURL, options: .atomic)
    }

    /// Restores the backup chosen before the last launch, if any. Call before anything reads its data.
    static func applyPending() -> Bool {
        guard let data = try? Data(contentsOf: pendingURL) else { return false }
        // Once only: a backup must not come back at a later launch.
        try? FileManager.default.removeItem(at: pendingURL)
        guard let backup = try? AppBackup.decode(data) else { return false }
        return (try? restore(backup)) != nil
    }

    /// Writes the backup's preferences and files over the current ones.
    private static func restore(_ backup: AppBackup) throws {
        let defaults = UserDefaults.standard
        for (key, value) in try backup.preferenceValues() { defaults.set(value, forKey: key) }
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        for (name, data) in backup.safeFiles {
            try data.write(to: supportDirectory.appendingPathComponent(name), options: .atomic)
        }
    }

    static var lastBackup: Date? { UserDefaults.standard.object(forKey: lastBackupKey) as? Date }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct BackupView: View {
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var message: String?
    @State private var restored = false
    @State private var pending: AppBackup?
    @State private var lastBackup = BackupService.lastBackup

    var body: some View {
        Form {
        Section {
            Button {
                do {
                    document = BackupDocument(data: try BackupService.make().encoded())
                    exporting = true
                } catch {
                    message = "Could not make the backup: \(error.localizedDescription)"
                }
            } label: {
                Label("Save a backup", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("exportBackup")
            Button {
                importing = true
            } label: {
                Label("Restore from a backup", systemImage: "square.and.arrow.down")
            }
            if let lastBackup {
                LabeledContent("Last backup", value: lastBackup.formatted(date: .abbreviated, time: .shortened))
            }
        } header: {
            Text("Backup")
        } footer: {
            Text("Your trips, calendar, commute trips, places, exit corrections and settings, in one file. Save it to iCloud Drive or Files before reinstalling Flink. Keys for lift status and push stay in the Keychain and are not included.")
        }
        }
        .navigationTitle("Backup")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                      defaultFilename: "Flink backup \(Date.now.formatted(.iso8601.year().month().day()))") { result in
            switch result {
            case .success:
                UserDefaults.standard.set(Date.now, forKey: BackupService.lastBackupKey)
                lastBackup = .now
            case let .failure(error):
                message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                pending = try AppBackup.decode(Data(contentsOf: url))
            } catch {
                message = error.localizedDescription
            }
        }
        .confirmationDialog("Restore this backup?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                guard let pending else { return }
                do {
                    try BackupService.restoreAtNextLaunch(pending)
                    restored = true
                } catch {
                    message = "Could not restore: \(error.localizedDescription)"
                }
                self.pending = nil
            }
        } message: {
            if let pending {
                Text("From \(pending.createdAt.formatted(date: .abbreviated, time: .shortened)). It replaces your trips, calendar and settings on this phone.")
            }
        }
        .alert("One more step", isPresented: $restored) {
            Button("OK") {}
        } message: {
            Text("Close Flink in the app switcher and open it again. Your backup is restored when it opens.")
        }
        .alert("Backup", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: {
            Text(message ?? "")
        }
    }
}

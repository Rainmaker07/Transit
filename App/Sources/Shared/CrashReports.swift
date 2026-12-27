import Foundation
import MetricKit

/// Crash and hang reports, kept on the phone. iOS collects them and hands them to the app the next time
/// it starts (MetricKit). Nothing is sent anywhere: the reports stay here until you share one yourself
/// from Settings › Advanced › Crash reports.
final class CrashReports: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashReports()

    struct Entry: Codable, Identifiable, Hashable, Sendable {
        var id: String
        var date: Date
        var crashes: Int
        var hangs: Int
        var cpuExceptions: Int
        var diskWrites: Int

        var title: String {
            var parts: [String] = []
            if crashes > 0 { parts.append(crashes == 1 ? "1 crash" : "\(crashes) crashes") }
            if hangs > 0 { parts.append(hangs == 1 ? "1 freeze" : "\(hangs) freezes") }
            if cpuExceptions > 0 { parts.append("too much processor use") }
            if diskWrites > 0 { parts.append("too many disk writes") }
            return parts.isEmpty ? "Report" : parts.joined(separator: ", ")
        }
    }

    private static let keep = 30
    private let queue = DispatchQueue(label: "de.rainmaker07.transit.crashreports")

    private var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CrashReports", isDirectory: true)
    }

    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    /// Start listening. Reports from earlier runs arrive shortly after.
    func start() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {}

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let received: [(Entry, Data)] = payloads.map { payload in
            let entry = Entry(id: UUID().uuidString,
                              date: payload.timeStampEnd,
                              crashes: payload.crashDiagnostics?.count ?? 0,
                              hangs: payload.hangDiagnostics?.count ?? 0,
                              cpuExceptions: payload.cpuExceptionDiagnostics?.count ?? 0,
                              diskWrites: payload.diskWriteExceptionDiagnostics?.count ?? 0)
            return (entry, payload.jsonRepresentation())
        }
        queue.async { [self] in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var entries = readIndex()
            for (entry, data) in received {
                try? data.write(to: file(for: entry))
                entries.append(entry)
            }
            entries.sort { $0.date > $1.date }
            for old in entries.dropFirst(Self.keep) { try? FileManager.default.removeItem(at: file(for: old)) }
            writeIndex(Array(entries.prefix(Self.keep)))
        }
    }

    /// Saved reports, newest first.
    func entries() -> [Entry] {
        queue.sync { readIndex() }
    }

    func file(for entry: Entry) -> URL {
        folder.appendingPathComponent("\(entry.id).json")
    }

    func delete(_ entry: Entry) {
        queue.sync {
            try? FileManager.default.removeItem(at: file(for: entry))
            writeIndex(readIndex().filter { $0.id != entry.id })
        }
    }

    func deleteAll() {
        queue.sync { try? FileManager.default.removeItem(at: folder) }
    }

    // Both only run on `queue`.
    private func readIndex() -> [Entry] {
        guard let data = try? Data(contentsOf: indexURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Entry].self, from: data)) ?? []
    }

    private func writeIndex(_ entries: [Entry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) { try? data.write(to: indexURL) }
    }
}

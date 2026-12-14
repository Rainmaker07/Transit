import SwiftUI
import TransitKit

/// The latest timetable requests: how long the service took to answer and how long the phone took to read it.
struct RequestTimingsView: View {
    @State private var entries: [RequestTimings.Entry] = []
    @AppStorage(TimetableServers.defaultsKey) private var serverChoice = TimetableServers.Choice.automatic.rawValue

    var body: some View {
        List {
            Section {
                Picker("Timetable server", selection: $serverChoice) {
                    ForEach(TimetableServers.Choice.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .accessibilityIdentifier("serverPicker")
                ForEach([TimetableServers.bvg, TimetableServers.vbb], id: \.self) { url in
                    let stat = TimetableServers.shared.stat(for: url)
                    LabeledContent(TimetableServers.name(of: url)) {
                        Text(stat.average.map { "\(Self.ms($0)) · \(stat.samples)×" } ?? "not asked yet")
                            .monospacedDigit()
                    }
                }
            } header: {
                Text("Server")
            } footer: {
                Text("BVG and VBB are two free servers with the same Berlin timetable. Automatic asks the one that has been quicker lately and switches to the other when one fails. Saved connections and trips can only be refreshed by the server they came from, so Flink tries the other one if the first doesn't know them.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            if entries.isEmpty {
                ContentUnavailableView("Nothing measured yet",
                                       systemImage: "stopwatch",
                                       description: Text("Search for a station or a connection, then come back here."))
            } else {
                Section {
                    ForEach(summaries, id: \.kind) { summary in
                        LabeledContent {
                            Text("\(Self.ms(summary.network)) + \(Self.ms(summary.decoding))")
                                .monospacedDigit()
                        } label: {
                            Text(summary.kind)
                            Text("\(summary.count)× · typical")
                        }
                    }
                } header: {
                    Text("Typical")
                } footer: {
                    Text("Service + phone. The first number is waiting for the timetable service, the second is reading its answer here.")
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("Latest") {
                    ForEach(entries) { entry in
                        LabeledContent {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(Self.ms(entry.network)) + \(Self.ms(entry.decoding))")
                                    .monospacedDigit()
                                Text(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } label: {
                            Text(entry.kind)
                            Text(entry.date.formatted(date: .omitted, time: .standard) + (entry.server.map { " · \($0)" } ?? ""))
                        }
                        .foregroundStyle(entry.network > 3 ? .orange : .primary)
                    }
                }
            }
        }
        .navigationTitle("Timetable speed")
        .refreshable { entries = RequestTimings.shared.latest }
        .onAppear { entries = RequestTimings.shared.latest }
    }

    private struct Summary {
        var kind: String
        var count: Int
        var network: TimeInterval
        var decoding: TimeInterval
    }

    /// The median per kind of request, so one slow answer doesn't skew it.
    private var summaries: [Summary] {
        Dictionary(grouping: entries, by: \.kind)
            .map { kind, list in
                func median(_ values: [TimeInterval]) -> TimeInterval {
                    let sorted = values.sorted()
                    return sorted[sorted.count / 2]
                }
                return Summary(kind: kind, count: list.count,
                               network: median(list.map(\.network)), decoding: median(list.map(\.decoding)))
            }
            .sorted { $0.kind < $1.kind }
    }

    private static func ms(_ seconds: TimeInterval) -> String {
        seconds >= 1 ? String(format: "%.1f s", seconds) : "\(Int((seconds * 1000).rounded())) ms"
    }
}

import SwiftUI
import TransitKit

/// The latest timetable requests: how long the service took to answer and how long the phone took to read it.
struct RequestTimingsView: View {
    @State private var entries: [RequestTimings.Entry] = []

    var body: some View {
        List {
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
                            Text(entry.date.formatted(date: .omitted, time: .standard))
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

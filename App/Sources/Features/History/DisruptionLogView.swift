import SwiftUI
import TransitKit

/// Opens the overview of disruptions on your trips.
struct DisruptionTarget: Hashable {}

/// Rides that ended early, and departures that were cancelled while you waited for them.
struct DisruptionLogView: View {
    @Environment(TakenTripStore.self) private var store

    var body: some View {
        let records = store.disruptionRecords
        let summary = DisruptionLog.summary(records)
        List {
            if records.isEmpty {
                Section {
                    Text("Nothing yet. After a trip, Flink looks up whether a train or bus you took ended early, and whether a departure was cancelled while you waited. It can only do that for a few hours after the trip, so open Flink soon after.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Section("By line") {
                    ForEach(summary) { line in
                        HStack(spacing: 10) {
                            LineBadge(line: Line(name: line.lineName, product: line.product), compact: true)
                            Text(summaryText(line)).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Section {
                    ForEach(records) { record in
                        NavigationLink(value: record.tripId) { row(record) }
                    }
                } header: {
                    Text("Every incident")
                } footer: {
                    Text("Only counted when a vehicle you rode ended at your stop or before it, or a departure you could have taken was cancelled while you were at the stop.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(GlassBackdrop())
        .navigationTitle("Cancellations & early ends")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("disruptionLog")
    }

    private func summaryText(_ line: DisruptionLog.LineSummary) -> String {
        var parts: [String] = []
        if line.endedEarly > 0 { parts.append(line.endedEarly == 1 ? "ended early once" : "ended early \(line.endedEarly)×") }
        if line.cancelled > 0 {
            var text = line.cancelled == 1 ? "1 cancelled departure" : "\(line.cancelled) cancelled departures"
            if line.waited >= 60 { text += " · \(Int(line.waited / 60)) min extra wait" }
            parts.append(text)
        }
        return parts.joined(separator: " · ")
    }

    private func row(_ record: DisruptionRecord) -> some View {
        HStack(alignment: .top, spacing: 10) {
            LineBadge(line: Line(name: record.lineName, product: record.product), compact: true)
            VStack(alignment: .leading, spacing: 2) {
                switch record.kind {
                case .endedEarly(let at, let planned):
                    Text("Ended early at \(StationName.display(at))").font(.subheadline.weight(.semibold))
                    Text("Planned to \(StationName.display(planned))").font(.caption).foregroundStyle(.secondary)
                case .cancelledConnection(let planned, let waited):
                    Text("\(Format.time(planned)) cancelled at \(StationName.display(record.station))").font(.subheadline.weight(.semibold))
                    Text(waited >= 60 ? "You left \(Int(waited / 60)) min later" : "You left right after")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(record.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

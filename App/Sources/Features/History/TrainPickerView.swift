import SwiftUI
import TransitKit

/// Lists the runs of a ride's line that left its start stop around the recorded time, so the train
/// that was really taken can replace the one first recorded.
struct TrainPickerView: View {
    let leg: TakenLeg
    let onPick: (TakenLeg) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bvgClient) private var client
    @State private var departures: [Departure] = []
    @State private var loading = true
    @State private var checking: String?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    HStack { ProgressView(); Text("Looking up departures").foregroundStyle(.secondary) }
                } else if departures.isEmpty {
                    Text("No departures of \(leg.lineName ?? "this line") from \(leg.origin) around that time.")
                        .foregroundStyle(.secondary)
                }
                ForEach(departures) { departure in
                    Button { Task { await pick(departure) } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(departure.bestTime?.formatted(date: .omitted, time: .shortened) ?? "")
                                    .font(.headline.monospacedDigit())
                                Text(row(departure)).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if checking == departure.id { ProgressView() }
                            else if departure.tripId == leg.tripId { Text("Now").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(checking != nil || departure.cancelled)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.orange)
                }
            }
            .navigationTitle("Which train?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await load() }
        }
    }

    private func row(_ departure: Departure) -> String {
        var parts: [String] = []
        if let direction = departure.direction { parts.append("to \(direction)") }
        if let platform = departure.platform { parts.append("platform \(platform)") }
        if departure.cancelled { parts.append("cancelled") }
        else if let delay = departure.delay, abs(delay) >= 60 {
            let minutes = Int((Double(delay) / 60).rounded())
            parts.append(minutes > 0 ? "+\(minutes) min" : "\(minutes) min")
        }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        defer { loading = false }
        guard let stopId = leg.originId, let around = leg.plannedDeparture ?? leg.departure else { return }
        let want = Self.key(leg.lineName ?? "")
        let found = (try? await client.departures(stopId: stopId, when: around.addingTimeInterval(-40 * 60), duration: 100, results: 80)) ?? []
        departures = found
            .filter { Self.key($0.line?.name ?? "") == want }
            .sorted { ($0.bestTime ?? .distantPast) < ($1.bestTime ?? .distantPast) }
    }

    private static func key(_ name: String) -> String {
        name.uppercased().replacingOccurrences(of: " ", with: "")
    }

    private func pick(_ departure: Departure) async {
        checking = departure.id
        message = nil
        defer { checking = nil }
        var changed = leg
        if let run = try? await client.trip(id: departure.tripId), changed.switchTo(departure: departure, run: run) {
            onPick(changed)
            dismiss()
        } else {
            message = "That train doesn't go on to \(leg.destination), or its stops couldn't be loaded."
        }
    }
}

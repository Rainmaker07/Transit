import SwiftUI
import TransitKit

/// One taken trip, ride by ride. Where an exit was recommended, the user can say which one they
/// really wanted; the next trip on that platform in the same direction then recommends it.
struct TakenTripDetailView: View {
    let tripId: UUID
    @Environment(TakenTripStore.self) private var store
    @State private var changing: LegRef?
    @State private var editing = false

    struct LegRef: Identifiable {
        var index: Int
        var id: Int { index }
    }

    var body: some View {
        if let trip = store.trip(id: tripId) {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(trip.departure.formatted(date: .complete, time: .shortened))
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text("\(trip.origin) → \(trip.destination)").font(.headline)
                        if let duration = trip.duration {
                            Text(Format.duration(duration)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }

                if let note = trip.note {
                    Section("Note") { Text(note).fixedSize(horizontal: false, vertical: true) }
                }

                Section("Route") {
                    ForEach(Array(trip.legs.enumerated()), id: \.offset) { index, leg in
                        if leg.isTransit {
                            rideRow(leg, index: index)
                        } else if leg.walking {
                            Label(walkText(leg), systemImage: "figure.walk")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Edit") { editing = true }
                    .accessibilityIdentifier("editTripButton")
            }
            .sheet(isPresented: $editing) { TripEditorView(tripId: tripId) }
            .sheet(item: $changing) { ref in
                if trip.legs.indices.contains(ref.index) {
                    ExitPicker(trip: trip, legIndex: ref.index)
                }
            }
        } else {
            ContentUnavailableView("Trip deleted", systemImage: "trash")
        }
    }

    @ViewBuilder private func delayLine(_ leg: TakenLeg) -> some View {
        if leg.cancelled == true {
            Label("Cancelled", systemImage: "xmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.red)
        } else if leg.departureDelay != nil || leg.arrivalDelay != nil {
            HStack(spacing: 10) {
                if let d = leg.departureDelay { delayText("Left", d) }
                if let a = leg.arrivalDelay { delayText("Arrived", a) }
            }
            .font(.caption.weight(.semibold))
        } else {
            Text("Delay not recorded").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func delayText(_ word: String, _ seconds: Int) -> some View {
        let minutes = Int((Double(seconds) / 60).rounded())
        let text = minutes == 0 ? "on time" : minutes > 0 ? "+\(minutes) min" : "\(minutes) min"
        return Text("\(word) \(text)").foregroundStyle(minutes >= 3 ? Color.red : minutes >= 1 ? Color.orange : Color.green)
    }

    private func rideRow(_ leg: TakenLeg, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                LineBadge(line: Line(name: leg.lineName ?? "?", product: leg.product), compact: true)
                if let direction = leg.direction {
                    Text("to \(direction)").font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text("\(Format.time(leg.departure)) – \(Format.time(leg.arrival))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text("\(leg.origin) → \(leg.destination)").font(.subheadline)
            delayLine(leg)
            if let early = leg.endedEarly {
                Label("Ended early at \(StationName.display(early.endedAt)) (planned to \(StationName.display(early.plannedEnd)))",
                      systemImage: "arrow.uturn.backward.circle")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(leg.cancelledBefore ?? [], id: \.self) { missed in
                Label("The \(Format.time(missed.plannedTime)) was cancelled", systemImage: "xmark.circle")
                    .font(.caption.weight(.semibold)).foregroundStyle(.red)
            }
            if leg.platformId != nil {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "door.left.hand.open").foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(leg.exitName.map { "Exit: \($0)" } ?? "No exit chosen")
                            .font(.footnote.weight(.semibold))
                        if let section = leg.section {
                            Text(section.instruction).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Change") { changing = LegRef(index: index) }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("changeExitButton")
                }
                .padding(10)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.vertical, 4)
    }

    private func walkText(_ leg: TakenLeg) -> String {
        if let distance = leg.distance, distance > 0 { return "Walk \(distance) m to \(leg.destination)" }
        return "Walk to \(leg.destination)"
    }
}

/// The exits of the arrival platform; choosing one fixes this trip and is remembered for the next.
private struct ExitPicker: View {
    let trip: TakenTrip
    let legIndex: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(TakenTripStore.self) private var store
    @Environment(ExitStore.self) private var exits

    private var leg: TakenLeg { trip.legs[legIndex] }

    var body: some View {
        NavigationStack {
            List {
                if let platformId = leg.platformId, let platform = exits.platform(id: platformId) {
                    Section {
                        ForEach(platform.exits) { exit in
                            Button { choose(exit) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(exit.name).foregroundStyle(.primary)
                                        Text(detail(for: exit)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if exit.id == leg.exitId {
                                        Image(systemName: "checkmark").foregroundStyle(.blue)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Exits at \(leg.destination)")
                    } footer: {
                        Text("Flink recommends the exit you choose here the next time you take the \(leg.lineName ?? "train") to \(leg.destination) and go on the same way.")
                    }
                    if let key = leg.preferenceKey, exits.preferences[key] != nil {
                        Section {
                            Button("Use the computed exit again", role: .destructive) {
                                exits.setPreferredExit(nil, for: key)
                                dismiss()
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("Platform not found", systemImage: "questionmark.circle",
                                           description: Text("The exit data for this platform has changed since the trip."))
                }
            }
            .navigationTitle("Which exit?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func detail(for exit: PlatformExit) -> String {
        var parts = [exit.kind.displayName]
        if let section = leg.option(for: exit)?.section { parts.append(section.displayName.lowercased() + " of the train") }
        if !exit.leadsTo.isEmpty { parts.append(exit.leadsTo.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private func choose(_ exit: PlatformExit) {
        if let platformId = leg.platformId, exit.id != leg.exitId, let platform = exits.platform(id: platformId) {
            let advised = platform.exits.first { $0.id == leg.exitId }
            let onward = leg.preferenceKey.flatMap { $0.split(separator: "|", maxSplits: 1).last.map(String.init) } ?? "end"
            exits.recordCorrection(platformId: platformId,
                                   notes: [OSMFix.preferenceNote(chosen: exit, advised: advised, onward: onward)])
        }
        store.setExit(exit, section: leg.option(for: exit)?.section, tripId: trip.id, legIndex: legIndex)
        if let key = leg.preferenceKey {
            exits.setPreferredExit(exit.id, for: key)
        }
        dismiss()
    }
}

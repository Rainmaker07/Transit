import MapKit
import SwiftUI
import TransitKit

/// Record the exits of a platform, for instance while standing on it.
struct ExitEditorView: View {
    struct Prefill {
        var station: Place
        var line: String
        var towards: Place?

        /// Prefill from a ride: its arrival station, its line, and the stop after it if known.
        init(leg: Leg) {
            station = leg.destination
            line = leg.line?.name ?? ""
            if let stopovers = leg.stopovers,
               let index = stopovers.lastIndex(where: { StopID.same($0.stop.id, leg.destination.id) }),
               index > 0 {
                towards = stopovers[index - 1].stop
            }
        }
    }

    enum PickTarget: String, Identifiable {
        case station, towards
        var id: String { rawValue }
    }

    let prefill: Prefill?
    var editing: PlatformExitInfo?

    @Environment(ExitStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(LocationProvider.self) private var location

    @State private var stationId = ""
    @State private var stationName = ""
    @State private var lines = ""
    @State private var towardsId: String?
    @State private var towardsName = ""
    @State private var exits: [PlatformExit] = []
    @State private var notes = ""
    @State private var picking: PickTarget?
    @State private var didLoad = false
    /// The exit whose location is being set on the map.
    @State private var placingId: String?

    init(prefill: Prefill?, editing: PlatformExitInfo? = nil) {
        self.prefill = prefill
        self.editing = editing
    }

    private var canSave: Bool {
        !stationName.isEmpty && !parsedLines.isEmpty && !towardsName.isEmpty && !exits.isEmpty
    }

    private var parsedLines: [String] {
        lines.split(whereSeparator: { $0 == "," || $0 == " " }).map { String($0).uppercased() }
    }

    var body: some View {
        Form {
            Section {
                Button { picking = .station } label: {
                    LabeledContent("Station", value: stationName.isEmpty ? "Choose…" : stationName)
                }
                TextField("Lines, e.g. U8", text: $lines)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button { picking = .towards } label: {
                    LabeledContent("Reference end faces", value: towardsName.isEmpty ? "Next station…" : towardsName)
                }
            } header: {
                Text("Platform")
            } footer: {
                Text("Stand facing the reference station (a neighbouring stop on this line). The far end of the platform in that direction is 100%, the end behind you is 0%.")
            }

            Section("Exits") {
                ForEach($exits) { $exit in
                    VStack(alignment: .leading) {
                        TextField("Name", text: $exit.name)
                        Picker("Type", selection: $exit.kind) {
                            ForEach(ExitKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        if exit.kind == .escalator {
                            Picker("Runs", selection: $exit.escalator) {
                                Text("Not known").tag(EscalatorRun?.none)
                                Text("Off the platform").tag(EscalatorRun?.some(.leaving))
                                Text("Only to the platform").tag(EscalatorRun?.some(.arriving))
                            }
                        }
                        HStack {
                            Text("Position")
                            Slider(value: $exit.position, in: 0...1)
                            Text("\(Int(exit.position * 100))%").monospacedDigit().frame(width: 44)
                        }
                        HStack {
                            Label(exit.coordinate == nil ? "No location yet" : "Location set",
                                  systemImage: exit.coordinate == nil ? "mappin.slash" : "mappin.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(exit.coordinate == nil ? Color.secondary : Color.green)
                            Spacer()
                            Button("Here") {
                                location.request()
                                if let here = location.coordinate { exit.coordinate = here }
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("exitHere")
                            Button("On map") { placingId = exit.id }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("exitOnMap")
                        }
                        CommaListField(title: "Leads to (streets, comma separated)", values: $exit.leadsTo)
                        CommaListField(title: "Transfers (lines, comma separated)", values: $exit.transfers)
                            .textInputAutocapitalization(.characters)
                    }
                }
                .onDelete { exits.remove(atOffsets: $0) }
                Button {
                    exits.append(PlatformExit(name: "Exit \(exits.count + 1)", position: 0.5))
                } label: {
                    Label("Add Exit", systemImage: "plus")
                }
            }

            Section("Notes") {
                TextField("Optional", text: $notes, axis: .vertical)
            }
        }
        .navigationTitle(editing == nil ? "New Platform" : "Edit Platform")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(!canSave)
            }
        }
        .sheet(item: $picking) { target in
            PlaceSearchView(title: target == .station ? "Station" : "Reference station",
                            stopsOnly: true, offerCurrentLocation: false) { place in
                switch target {
                case .station:
                    stationId = StopID.normalize(place.id)
                    stationName = place.name
                case .towards:
                    towardsId = StopID.normalize(place.id)
                    towardsName = place.name
                }
            }
        }
        .sheet(isPresented: Binding(get: { placingId != nil }, set: { if !$0 { placingId = nil } })) {
            if let id = placingId, let index = exits.firstIndex(where: { $0.id == id }) {
                ExitLocationPicker(
                    centre: exits[index].coordinate ?? editing?.center ?? prefill?.station.coordinate
                        ?? exits.compactMap(\.coordinate).first ?? Coordinate(latitude: 52.52, longitude: 13.405),
                    current: exits[index].coordinate
                ) { exits[index].coordinate = $0 }
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let editing {
            stationId = editing.stationId
            stationName = editing.stationName
            lines = editing.lines.joined(separator: ", ")
            towardsId = editing.towardsStopId
            towardsName = editing.towardsStopName
            exits = editing.exits
            notes = editing.notes ?? ""
        } else if let prefill {
            stationId = StopID.normalize(prefill.station.id)
            stationName = prefill.station.name
            lines = prefill.line
            if let towards = prefill.towards {
                towardsId = StopID.normalize(towards.id)
                towardsName = towards.name
            }
        }
    }

    private func save() {
        let info = PlatformExitInfo(
            id: editing?.id ?? UUID().uuidString,
            stationId: stationId,
            stationName: stationName,
            lines: parsedLines,
            towardsStopId: towardsId,
            towardsStopName: towardsName,
            exits: exits,
            verified: false,
            notes: notes.isEmpty ? nil : notes,
            userContributed: true,
            // Keep the platform's geometry when correcting imported data.
            ends: editing?.ends,
            center: editing?.center,
            platformRefs: editing?.platformRefs ?? [],
            source: editing?.source.map { "\($0), corrected by you" }
        )
        store.save(info)
        dismiss()
    }
}


/// Tap the map where the exit comes out. With the nearby bus stops and tram stops in mind, this is
/// what lets the app pick the right exit for a change.
struct ExitLocationPicker: View {
    let centre: Coordinate
    let current: Coordinate?
    let onPick: (Coordinate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Coordinate?

    var body: some View {
        NavigationStack {
            MapReader { proxy in
                Map(initialPosition: .camera(MapCamera(
                    centerCoordinate: CLLocationCoordinate2D(latitude: centre.latitude, longitude: centre.longitude),
                    distance: 400))) {
                    if let point = chosen ?? current {
                        Marker("Exit", systemImage: "figure.walk.departure",
                               coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
                            .tint(.blue)
                    }
                }
                .onTapGesture { position in
                    if let coordinate = proxy.convert(position, from: .local) {
                        chosen = Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
                    }
                }
            }
            .navigationTitle("Where is the exit?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        if let chosen { onPick(chosen) }
                        dismiss()
                    }
                    .disabled(chosen == nil)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Tap the map where the exit leads out to the street.")
                    .font(.footnote)
                    .padding(8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
    }
}

/// A list typed as text. It keeps the text as typed: put together again from the list at every key,
/// a comma or space at the end would vanish as soon as it is typed.
private struct CommaListField: View {
    let title: String
    @Binding var values: [String]
    @State private var typed: String?

    var body: some View {
        TextField(title, text: Binding(
            get: { typed ?? values.joined(separator: ", ") },
            set: { text in
                typed = text
                values = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
        ))
    }
}

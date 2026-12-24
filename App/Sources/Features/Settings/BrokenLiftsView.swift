import MapKit
import SwiftUI
import TransitKit

/// Every lift and escalator in Berlin that accessibility.cloud lists, with the broken ones first.
struct BrokenLiftsView: View {
    @Environment(LiftStatusStore.self) private var lifts
    @State private var kind: Filter = .all
    @State private var query = ""
    @State private var showWorking = false

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", lifts = "Lifts", escalators = "Escalators"
        var id: String { rawValue }
    }

    private var matching: [Facility] {
        lifts.network.filter { item in
            switch kind {
            case .all: return true
            case .lifts: return item.kind == .elevator
            case .escalators: return item.kind == .escalator
            }
        }
        .filter { query.isEmpty || ($0.stationName ?? $0.description ?? "").localizedCaseInsensitiveContains(query) }
    }

    private func byStation(_ items: [Facility]) -> [Facility] {
        items.sorted { ($0.stationName ?? "~") < ($1.stationName ?? "~") }
    }

    var body: some View {
        // Once per redraw: Berlin has thousands of them.
        let matching = matching
        let broken = byStation(matching.filter(\.isOutOfOrder))
        let working = showWorking ? byStation(matching.filter { !$0.isOutOfOrder }) : []
        List {
            if !lifts.hasCloudToken {
                Section {
                    Text("This overview needs an accessibility.cloud app token. Add one under Live lift status.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Section {
                    Picker("Show", selection: $kind) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("brokenKind")
                    summary(of: matching, out: broken.count)
                }
                if !broken.isEmpty {
                    Section("Out of order") {
                        BrokenMap(items: broken).listRowInsets(EdgeInsets())
                        ForEach(Array(broken.enumerated()), id: \.offset) { _, item in row(item) }
                    }
                } else if !lifts.network.isEmpty {
                    Section {
                        Label("Nothing is listed as out of order.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                if !working.isEmpty {
                    Section("Working") {
                        ForEach(Array(working.enumerated()), id: \.offset) { _, item in row(item) }
                    }
                }
                if !lifts.network.isEmpty {
                    Section {
                        Toggle("Also list working ones", isOn: $showWorking)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Station")
        .navigationTitle("Broken lifts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                Task { await lifts.loadNetwork(force: true) }
            } label: {
                if lifts.networkLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
            }
            .disabled(!lifts.hasCloudToken || lifts.networkLoading)
            .accessibilityLabel("Refresh")
        }
        .task { await lifts.loadNetwork() }
        .accessibilityIdentifier("brokenLiftsScreen")
    }

    @ViewBuilder private func summary(of matching: [Facility], out: Int) -> some View {
        if lifts.networkLoading && lifts.network.isEmpty {
            HStack { ProgressView(); Text("Loading all of Berlin") }
        } else if let error = lifts.networkError, lifts.network.isEmpty {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if lifts.network.isEmpty {
            Text("accessibility.cloud listed no lifts or escalators for Berlin.")
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let network = lifts.network
            let unknown = matching.filter { $0.state == .unknown }.count
            VStack(alignment: .leading, spacing: 4) {
                Text("\(out) of \(matching.count) out of order").font(.headline)
                let liftCount = network.filter { $0.kind == .elevator }.count
                let escalatorCount = network.filter { $0.kind == .escalator }.count
                Text("accessibility.cloud lists \(liftCount) lifts and \(escalatorCount) escalators for Berlin.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("brokenCounts")
                if unknown > 0 {
                    Text("\(unknown) have no live status.").font(.caption).foregroundStyle(.secondary)
                }
                if let loaded = lifts.networkLoaded {
                    Text("Updated \(loaded.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ item: Facility) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item.kind == .escalator ? "figure.stairs" : "arrow.up.arrow.down.square")
                .foregroundStyle(item.isOutOfOrder ? Color.red : (item.state == .unknown ? Color.secondary : Color.green))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.stationName ?? item.description ?? (item.kind == .escalator ? "Escalator" : "Lift"))
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(item.kind == .escalator ? "Escalator" : "Lift") · \(item.isOutOfOrder ? "out of order" : (item.state == .unknown ? "no live status" : "working"))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BrokenMap: View {
    let items: [Facility]

    var body: some View {
        Map(initialPosition: .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 52.52, longitude: 13.40),
            span: MKCoordinateSpan(latitudeDelta: 0.35, longitudeDelta: 0.5)))) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if let c = item.coordinate {
                    Annotation(item.stationName ?? "", coordinate: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)) {
                        Image(systemName: item.kind == .escalator ? "figure.stairs" : "arrow.up.arrow.down.square.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.red, in: Circle())
                    }
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: 260)
        .accessibilityIdentifier("brokenMap")
    }
}

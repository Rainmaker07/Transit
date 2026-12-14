import SwiftUI
import MapKit
import TransitKit

/// Where a tile in the history leads: the lines or stations of one kind of vehicle, ticked off.
struct ProgressTarget: Hashable {
    enum Kind: Hashable { case lines, stopped, passed }
    var product: Product?
    var kind: Kind
}

struct ProgressTile: View {
    let icon: String
    let tint: Color
    let done: Int
    let total: Int?
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(done)").font(.title3.weight(.heavy)).monospacedDigit()
                if let total {
                    Text("/\(total)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            // The bar's place stays even without a total, so the tiles of a row are equally tall.
            if let total, total > 0 {
                ProgressView(value: Double(min(done, total)), total: Double(total)).tint(tint)
            } else {
                Color.clear.frame(height: 5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(10)
        .glassPanel(cornerRadius: 16)
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// The counts of the whole network and of each kind of vehicle, as tiles that open their lists.
struct ProgressSection: View {
    let progress: TravelProgress
    let open: (ProgressTarget) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("All of Berlin").font(.headline)
                HStack(alignment: .top, spacing: 10) {
                    tile(progress.all, .stopped, icon: "mappin.circle.fill", tint: .green, label: "stations stopped at")
                    tile(progress.all, .passed, icon: "arrow.right.circle.fill", tint: .blue, label: "stations passed through")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(progress.modes) { mode in
                if let product = mode.product {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Circle().fill(LineColors.background(for: product)).frame(width: 12, height: 12)
                            Text(product.displayName).font(.headline)
                        }
                        HStack(alignment: .top, spacing: 10) {
                            tile(mode, .lines, icon: "list.bullet.rectangle.fill", tint: LineColors.background(for: product),
                                 label: mode.hasLineCatalogue ? "lines ridden" : "lines ridden so far")
                            tile(mode, .stopped, icon: "mappin.circle.fill", tint: .green,
                                 label: mode.hasStationCatalogue ? "stations stopped at" : "stops stopped at")
                            tile(mode, .passed, icon: "arrow.right.circle.fill", tint: .blue,
                                 label: mode.hasStationCatalogue ? "stations passed" : "stops passed")
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func tile(_ mode: TravelProgress.Mode, _ kind: ProgressTarget.Kind, icon: String, tint: Color, label: String) -> some View {
        let done: Int
        let total: Int?
        switch kind {
        case .lines:
            done = mode.linesRidden
            total = mode.hasLineCatalogue ? mode.lines.count : nil
        case .stopped:
            done = mode.stoppedCount
            total = mode.hasStationCatalogue ? mode.stations.count : nil
        case .passed:
            done = mode.passedCount
            total = mode.hasStationCatalogue ? mode.stations.count : nil
        }
        return Button { open(ProgressTarget(product: mode.product, kind: kind)) } label: {
            ProgressTile(icon: icon, tint: tint, done: done, total: total, label: label)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("progress-\(mode.id)-\(kind)")
    }
}

/// Every line or station of a kind, with those the user has been on ticked off.
struct ProgressListView: View {
    @Environment(TakenTripStore.self) private var store
    let target: ProgressTarget

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", done = "Ticked", todo = "Not yet"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var query = ""

    private var progress: TravelProgress { TravelProgress.current(trips: store.trips) }

    private var mode: TravelProgress.Mode {
        if let product = target.product, let found = progress.modes.first(where: { $0.product == product }) { return found }
        return progress.all
    }

    private var title: String {
        let kind = target.product?.displayName ?? "Berlin"
        switch target.kind {
        case .lines: return "\(kind) lines"
        case .stopped: return "\(kind) stations stopped at"
        case .passed: return "\(kind) stations passed through"
        }
    }

    var body: some View {
        let mode = self.mode
        List {
            Section {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            } footer: {
                footer(mode)
            }
            switch target.kind {
            case .lines:
                let rows = mode.lines.filter { keep($0.rides > 0) && matches($0.name) }
                Section(summary(done: mode.linesRidden, total: mode.hasLineCatalogue ? mode.lines.count : nil, word: "lines")) {
                    ForEach(rows) { line in
                        HStack(spacing: 10) {
                            tick(line.rides > 0)
                            LineBadge(line: Line(name: line.name, product: target.product), compact: true)
                            Spacer()
                            if line.rides > 0 {
                                Text(line.rides == 1 ? "1×" : "\(line.rides)×").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            case .stopped, .passed:
                let stopped = target.kind == .stopped
                let rows = mode.stations.filter { keep(stopped ? $0.stopped > 0 : $0.stopped > 0 || $0.passed > 0) && matches($0.name) }
                Section(summary(done: stopped ? mode.stoppedCount : mode.passedCount,
                                total: mode.hasStationCatalogue ? mode.stations.count : nil, word: "stations")) {
                    ForEach(rows) { station in
                        HStack(spacing: 10) {
                            tick(stopped ? station.stopped > 0 : station.stopped > 0 || station.passed > 0)
                            Text(station.name).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if station.stopped > 0 {
                                Text(stopped ? (station.stopped == 1 ? "1×" : "\(station.stopped)×")
                                     : (station.stopped == 1 ? "stopped 1×" : "stopped \(station.stopped)×"))
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if station.passed > 0 {
                                Text("passed").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: target.kind == .lines ? "Line" : "Station")
        .accessibilityIdentifier("progressList")
    }

    @ViewBuilder private func footer(_ mode: TravelProgress.Mode) -> some View {
        switch target.kind {
        case .lines where !mode.hasLineCatalogue:
            Text("Flink has no full list of \(target.product?.displayName ?? "these") lines, so this shows the ones you rode.")
        case .stopped, .passed:
            if !mode.hasStationCatalogue {
                Text("Flink has no full list of \(target.product?.displayName ?? "these") stops, so this shows the ones you used.")
            } else if target.kind == .passed {
                Text("Every station the vehicle went through, including where you got on and off. Stations in between are recorded for trips ticked from this version on.")
            }
        default:
            EmptyView()
        }
    }

    private func summary(done: Int, total: Int?, word: String) -> String {
        total.map { "\(done) of \($0) \(word)" } ?? "\(done) \(word)"
    }

    private func keep(_ ticked: Bool) -> Bool {
        switch filter {
        case .all: return true
        case .done: return ticked
        case .todo: return !ticked
        }
    }

    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private func tick(_ done: Bool) -> some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? Color.green : Color.secondary.opacity(0.5))
    }
}

/// The network with the lines you rode in their colours, thicker the more often, and the stations
/// you stopped at marked. Lines you haven't ridden are grey.
struct NetworkHeatView: View {
    @Environment(TakenTripStore.self) private var store
    var preview = false

    var body: some View {
        let progress = TravelProgress.current(trips: store.trips)
        let segments = RideSegments.segments(for: store.trips, map: OfflineNetwork.shared?.map)
        if let map = OfflineNetwork.shared?.map {
            Map(initialPosition: .region(MKCoordinateRegion(center: CLLocationCoordinate2D.berlin,
                                                            span: MKCoordinateSpan(latitudeDelta: 0.45, longitudeDelta: 0.6)))) {
                ForEach(map.lines) { line in
                    ForEach(Array(line.paths.enumerated()), id: \.offset) { _, path in
                        MapPolyline(coordinates: path.map(\.cl))
                            .stroke(Color.gray.opacity(0.35), lineWidth: 1.5)
                    }
                }
                // Only the stretch ridden, from where you got on to where you got off.
                ForEach(segments) { segment in
                    MapPolyline(coordinates: segment.coordinates.map(\.cl))
                        .stroke(LineColors.background(for: Line(name: segment.line, product: segment.product)),
                                lineWidth: CGFloat(4 + min(segment.count - 1, 5)))
                }
                if !preview {
                    ForEach(progress.all.stations.filter { $0.stopped > 0 && $0.coordinate != nil }) { station in
                        Annotation(station.name, coordinate: station.coordinate!.cl, anchor: .center) {
                            Circle().fill(.yellow).frame(width: 9, height: 9).overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                        }
                    }
                }
            }
            .mapControls { if !preview { MapCompass() } }
            .allowsHitTesting(!preview)
        } else {
            ContentUnavailableView("Network not loaded", systemImage: "map")
        }
    }
}

/// The connections ridden most, each with a bar and tint that grow with how often.
struct ConnectionHeat: View {
    let routes: [TripStats.Count<String>]

    var body: some View {
        let most = Double(max(routes.first?.count ?? 1, 1))
        ForEach(routes.prefix(8), id: \.key) { route in
            let heat = Double(route.count) / most
            HStack {
                Text(route.key).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text(route.count == 1 ? "1×" : "\(route.count)×").font(.caption.bold()).monospacedDigit()
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(Color.orange.opacity(0.12 + 0.55 * heat), in: RoundedRectangle(cornerRadius: 10))
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .combine)
        }
    }
}

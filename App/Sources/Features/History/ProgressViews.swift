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

    private func mode(in progress: TravelProgress) -> TravelProgress.Mode {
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
        if let network = store.network {
            list(mode(in: network.progress))
        } else {
            ProgressView().navigationTitle(title)
        }
    }

    private func list(_ mode: TravelProgress.Mode) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                filterBar
                switch target.kind {
                case .lines:
                    let rows = mode.lines.filter { keep($0.rides > 0) && matches($0.name) }
                    header(summary(done: mode.linesRidden, total: mode.hasLineCatalogue ? mode.lines.count : nil, word: "lines"),
                           done: mode.linesRidden, total: mode.hasLineCatalogue ? mode.lines.count : nil)
                    card(rows) { line in lineRow(line) }
                case .stopped, .passed:
                    let stopped = target.kind == .stopped
                    let rows = mode.stations.filter { keep(stopped ? $0.stopped > 0 : $0.stopped > 0 || $0.passed > 0) && matches($0.name) }
                    let done = stopped ? mode.stoppedCount : mode.passedCount
                    header(summary(done: done, total: mode.hasStationCatalogue ? mode.stations.count : nil, word: "stations"),
                           done: done, total: mode.hasStationCatalogue ? mode.stations.count : nil)
                    card(rows) { station in stationRow(station, stopped: stopped) }
                }
                footer(mode)
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .background(GlassBackdrop())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: target.kind == .lines ? "Line" : "Station")
        .accessibilityIdentifier("progressList")
    }

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(Filter.allCases) { item in
                Button { withAnimation(.snappy) { filter = item } } label: {
                    Text(item.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(filter == item ? Color.primary : Color.secondary)
                        .background {
                            if filter == item { Capsule().fill(.background.opacity(0.85)).shadow(color: .black.opacity(0.08), radius: 4, y: 1) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassCapsule()
        .padding(.top, 6)
    }

    private func header(_ text: String, done: Int, total: Int?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.title3.weight(.bold))
            if let total, total > 0 {
                ProgressView(value: Double(done), total: Double(total)).tint(.green)
            }
        }
        .padding(.horizontal, 6)
    }

    private func card<Row: Identifiable, Content: View>(_ rows: [Row], @ViewBuilder content: @escaping (Row) -> Content) -> some View {
        // Lazy: only the rows on screen are built, however many thousand stops the list has.
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                content(row)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                if row.id != rows.last?.id { Divider().padding(.leading, 52) }
            }
            if rows.isEmpty {
                Text("Nothing here.").font(.subheadline).foregroundStyle(.secondary).padding(20)
            }
        }
        .frame(maxWidth: .infinity)
        // Not glass: a panel thousands of rows tall is too large to be blurred while scrolling.
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func lineRow(_ line: TravelProgress.LineEntry) -> some View {
        HStack(alignment: .center, spacing: 12) {
            tick(line.rides > 0)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    LineBadge(line: Line(name: line.name, product: target.product), compact: true)
                    if line.termini.count == 2 {
                        Text("\(line.termini[0]) ↔ \(line.termini[1])")
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if line.rides > 0 {
                    Text(rideText(line)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func rideText(_ line: TravelProgress.LineEntry) -> String {
        var parts = [line.rides == 1 ? "Ridden once" : "Ridden \(line.rides)×"]
        if let last = line.lastRidden { parts.append("last " + last.formatted(.dateTime.day().month(.abbreviated))) }
        if !line.towards.isEmpty { parts.append("towards " + line.towards.prefix(2).joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private func stationRow(_ station: TravelProgress.StationEntry, stopped: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            tick(stopped ? station.stopped > 0 : station.stopped > 0 || station.passed > 0)
            VStack(alignment: .leading, spacing: 6) {
                Text(station.name).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                if !station.lines.isEmpty {
                    // The lines that call here, as on the lines ridden list.
                    FlowLayout(spacing: 4) {
                        ForEach(station.lines, id: \.self) { line in
                            LineBadge(line: Line(name: line.name, product: line.product), compact: true)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            if station.stopped > 0 {
                Text(stopped ? (station.stopped == 1 ? "1×" : "\(station.stopped)×")
                     : (station.stopped == 1 ? "stopped 1×" : "stopped \(station.stopped)×"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, 2)
            } else if station.passed > 0 {
                Text("passed").font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .combine)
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
            .font(.title3)
            .foregroundStyle(done ? Color.green : Color.secondary.opacity(0.4))
            .frame(width: 26)
    }
}

/// The network with the lines you rode in their colours, thicker the more often, and the stations
/// you stopped at marked. Lines you haven't ridden are grey.
struct NetworkHeatView: View {
    @Environment(TakenTripStore.self) private var store

    var body: some View {
        if let map = OfflineNetwork.shared?.map, let network = store.network {
            Map(initialPosition: .region(MKCoordinateRegion(center: CLLocationCoordinate2D.berlin,
                                                            span: MKCoordinateSpan(latitudeDelta: 0.45, longitudeDelta: 0.6)))) {
                ForEach(map.lines) { line in
                    ForEach(Array(line.paths.enumerated()), id: \.offset) { _, path in
                        MapPolyline(coordinates: path.map(\.cl))
                            .stroke(Color.gray.opacity(0.35), lineWidth: 1.5)
                    }
                }
                // Only the stretch ridden, from where you got on to where you got off.
                ForEach(network.segments) { segment in
                    MapPolyline(coordinates: segment.coordinates.map(\.cl))
                        .stroke(LineColors.background(for: Line(name: segment.line, product: segment.product)),
                                lineWidth: CGFloat(4 + min(segment.count - 1, 5)))
                }
                ForEach(network.progress.all.stations.filter { $0.stopped > 0 && $0.coordinate != nil }) { station in
                    Annotation(station.name, coordinate: station.coordinate!.cl, anchor: .center) {
                        Circle().fill(.yellow).frame(width: 9, height: 9).overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                    }
                }
            }
            .mapControls { MapCompass() }
        } else if store.network == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Network not loaded", systemImage: "map")
        }
    }
}

/// The ridden stretches in the list: drawn, not a live map, which would slow down opening the history.
struct NetworkPreview: View {
    @Environment(TakenTripStore.self) private var store

    var body: some View {
        ZStack {
            RecapPage.night
            if let network = store.network {
                RideMap(segments: network.segments, isStill: true, insets: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
            } else {
                ProgressView().tint(.white)
            }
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

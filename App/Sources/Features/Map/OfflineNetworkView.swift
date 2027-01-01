import SwiftUI
import TransitKit

/// The S-Bahn, U-Bahn and tram network drawn from data in the app, without map tiles, so it works
/// in tunnels and with no signal. Pinch to zoom, drag to move, tap a station.
struct OfflineNetworkView: View {
    @Environment(LocationProvider.self) private var location
    @Environment(\.bvgClient) private var client
    @Environment(\.dismiss) private var dismiss

    @State private var products: Set<Product> = [.suburban, .subway]
    @State private var scale: Double = 0.02          // points per metre
    @State private var offset: CGSize = .zero         // points, of the origin from the view's centre
    @State private var gestureScale: Double = 1
    @State private var gestureOffset: CGSize = .zero
    @State private var selected: NetworkMap.Station?
    @State private var query = ""
    @State private var didFit = false

    private let network = OfflineNetwork.shared

    var body: some View {
        NavigationStack {
            Group {
                if let network, !network.map.isEmpty {
                    GeometryReader { geometry in
                        mapCanvas(network, size: geometry.size)
                            .onAppear { if !didFit { fit(network, size: geometry.size) } }
                    }
                    .background(Color(.systemBackground))
                    .overlay(alignment: .bottomLeading) {
                        Text(network.map.attribution ?? "© OpenStreetMap contributors")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                    .overlay(alignment: .bottomTrailing) { locateButton(network) }
                } else {
                    ContentUnavailableView("Network map not loaded yet",
                                           systemImage: "map",
                                           description: Text("The next app build includes the network from OpenStreetMap."))
                }
            }
            .navigationTitle("Network")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Station")
            .searchSuggestions {
                if let network {
                    ForEach(network.map.search(query).prefix(8)) { station in
                        Button {
                            focus(on: station)
                            query = ""
                        } label: {
                            Text(station.name)
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach([Product.suburban, .subway, .tram], id: \.self) { product in
                            Toggle(product.displayName, isOn: Binding(
                                get: { products.contains(product) },
                                set: { on in if on { products.insert(product) } else { products.remove(product) } }
                            ))
                        }
                    } label: {
                        Label("Lines", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
            .sheet(item: $selected) { station in
                OfflineStationSheet(station: station)
                    .presentationDetents([.height(260), .medium])
            }
        }
    }

    // MARK: Drawing

    private func mapCanvas(_ network: OfflineNetwork, size: CGSize) -> some View {
        // The offset grows with the scale, so what is in the middle stays there while pinching.
        let factor = zoomFactor(gestureScale)
        let scale = self.scale * factor
        let offset = CGSize(width: self.offset.width * factor + gestureOffset.width, height: self.offset.height * factor + gestureOffset.height)
        // Trams under the trains, the U-Bahn on top.
        let visible = network.map.lines(of: products).sorted { order($0.product) < order($1.product) }
        let names = Set(visible.map(\.name))
        return Canvas { context, size in
            let centre = CGPoint(x: size.width / 2 + offset.width, y: size.height / 2 + offset.height)
            let transform = CGAffineTransform(translationX: centre.x, y: centre.y).scaledBy(x: scale, y: scale)
            for line in visible {
                guard let path = network.paths[line.name] else { continue }
                let width: Double = line.product == .tram ? 2 : 3.5
                context.stroke(path.applying(transform),
                               with: .color(LineColors.background(for: Line(name: line.name, product: line.product))),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            // Measuring and placing the names is the slow part: not while the fingers are still pinching.
            let showLabels = scale > 0.06 && gestureScale == 1
            let dot: Double = scale > 0.04 ? 7 : 4.5
            var labelled: [(station: NetworkMap.Station, point: CGPoint)] = []
            for station in network.map.stations where station.lines.contains(where: names.contains) {
                let p = network.projection.point(station.coordinate)
                let point = CGPoint(x: centre.x + p.x * scale, y: centre.y + p.y * scale)
                guard point.x > -60, point.y > -20, point.x < size.width + 60, point.y < size.height + 20 else { continue }
                let rect = CGRect(x: point.x - dot / 2, y: point.y - dot / 2, width: dot, height: dot)
                context.fill(Path(ellipseIn: rect), with: .color(.white))
                context.stroke(Path(ellipseIn: rect), with: .color(.primary), lineWidth: 1.2)
                labelled.append((station, point))
            }
            if showLabels {
                // Interchanges first; a name that would overlap one already placed or a station, or would
                // leave the map, goes to the left of its dot, or is left out until you zoom in far enough.
                let attribution = context.resolve(Text(network.map.attribution ?? "© OpenStreetMap contributors").font(.caption2))
                    .measure(in: size)
                var taken = [CGRect(x: 0, y: size.height - attribution.height - 16,
                                    width: attribution.width + 16, height: attribution.height + 16),
                             // The button that shows your position.
                             CGRect(x: size.width - 70, y: size.height - 70, width: 70, height: 70)]
                let dots = labelled.map { CGRect(x: $0.point.x - dot / 2, y: $0.point.y - dot / 2, width: dot, height: dot) }
                let canvas = CGRect(origin: .zero, size: size)
                for item in labelled.sorted(by: { $0.station.lines.count > $1.station.lines.count }) {
                    let text = context.resolve(Text(item.station.name).font(.caption2.weight(.semibold)).foregroundColor(.primary))
                    let measured = text.measure(in: CGSize(width: 400, height: 40))
                    for x in [item.point.x + dot, item.point.x - dot - measured.width] {
                        let box = CGRect(x: x, y: item.point.y - measured.height / 2, width: measured.width, height: measured.height)
                        guard canvas.contains(box), !taken.contains(where: { $0.intersects(box.insetBy(dx: -2, dy: -1)) }),
                              !dots.contains(where: { $0.intersects(box) }) else { continue }
                        taken.append(box.insetBy(dx: -2, dy: -1))
                        context.draw(text, at: CGPoint(x: x, y: item.point.y), anchor: .leading)
                        break
                    }
                }
            }
            if let here = location.coordinate {
                let p = network.projection.point(here)
                let point = CGPoint(x: centre.x + p.x * scale, y: centre.y + p.y * scale)
                context.fill(Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)), with: .color(.blue.opacity(0.25)))
                context.fill(Path(ellipseIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)), with: .color(.blue))
            }
        }
        .contentShape(Rectangle())
        .gesture(
            SimultaneousGesture(
                MagnifyGesture().onChanged { gestureScale = $0.magnification }
                    .onEnded { value in
                        let factor = zoomFactor(value.magnification)
                        self.scale *= factor
                        self.offset = CGSize(width: self.offset.width * factor, height: self.offset.height * factor)
                        gestureScale = 1
                    },
                DragGesture(minimumDistance: 4).onChanged { gestureOffset = $0.translation }
                    .onEnded { value in
                        self.offset.width += value.translation.width
                        self.offset.height += value.translation.height
                        gestureOffset = .zero
                    }
            )
        )
        .onTapGesture(count: 2) { location in zoom(by: 2, at: location, size: size) }
        .onTapGesture { location in tap(at: location, size: size, network: network) }
        .accessibilityIdentifier("offlineNetworkMap")
        .accessibilityLabel("Network map")
    }

    private func order(_ product: Product) -> Int {
        switch product {
        case .tram: return 0
        case .suburban: return 1
        default: return 2
        }
    }

    /// How far a pinch really zooms, within the limits.
    private func zoomFactor(_ magnification: Double) -> Double { clampScale(scale * magnification) / scale }

    private func clampScale(_ value: Double) -> Double { min(max(value, 0.004), 0.5) }

    private func zoom(by factor: Double, at point: CGPoint, size: CGSize) {
        let newScale = clampScale(scale * factor)
        let applied = newScale / scale
        // Keep the tapped point under the finger.
        let dx = point.x - size.width / 2 - offset.width
        let dy = point.y - size.height / 2 - offset.height
        withAnimation(.easeOut(duration: 0.25)) {
            offset.width -= dx * (applied - 1)
            offset.height -= dy * (applied - 1)
            scale = newScale
        }
    }

    private func tap(at point: CGPoint, size: CGSize, network: OfflineNetwork) {
        let x = (point.x - size.width / 2 - offset.width) / scale
        let y = (point.y - size.height / 2 - offset.height) / scale
        let coordinate = network.projection.coordinate(x: x, y: y)
        selected = network.map.station(near: coordinate, within: 24 / scale, products: products)
    }

    // MARK: Moving

    private func fit(_ network: OfflineNetwork, size: CGSize) {
        didFit = true
        if let here = location.coordinate, let bounds = network.map.bounds,
           (bounds.southWest.latitude...bounds.northEast.latitude).contains(here.latitude),
           (bounds.southWest.longitude...bounds.northEast.longitude).contains(here.longitude) {
            centre(on: here, network: network, scale: 0.08)
            return
        }
        guard let bounds = network.map.bounds else { return }
        let a = network.projection.point(bounds.southWest), b = network.projection.point(bounds.northEast)
        let width = abs(b.x - a.x), height = abs(b.y - a.y)
        scale = clampScale(min(size.width / max(width, 1), size.height / max(height, 1)) * 0.95)
        offset = CGSize(width: -(a.x + b.x) / 2 * scale, height: -(a.y + b.y) / 2 * scale)
    }

    private func centre(on coordinate: Coordinate, network: OfflineNetwork, scale newScale: Double? = nil) {
        let p = network.projection.point(coordinate)
        withAnimation(.easeOut(duration: 0.3)) {
            if let newScale { scale = newScale }
            offset = CGSize(width: -p.x * scale, height: -p.y * scale)
        }
    }

    private func focus(on station: NetworkMap.Station) {
        guard let network else { return }
        centre(on: station.coordinate, network: network, scale: max(scale, 0.12))
        selected = station
    }

    private func locateButton(_ network: OfflineNetwork) -> some View {
        Button {
            location.request()
            if let here = location.coordinate { centre(on: here, network: network, scale: max(scale, 0.08)) }
        } label: {
            Image(systemName: "location.fill")
                .font(.title3)
                .frame(width: 46, height: 46)
                .glassPanel(cornerRadius: 23)
        }
        .buttonStyle(.plain)
        .padding(12)
        .accessibilityLabel("Show my position")
    }
}

/// The network loaded once from the app's bundle, with its tracks as paths in metres.
final class OfflineNetwork: @unchecked Sendable {
    let map: NetworkMap
    let projection: CityProjection
    /// Each line's tracks, in metres east and south of the projection's origin.
    let paths: [String: Path]

    static let shared: OfflineNetwork? = {
        guard let url = Bundle.main.url(forResource: "network", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let map = try? NetworkMap.load(from: data) else { return nil }
        return OfflineNetwork(map: map)
    }()

    init(map: NetworkMap) {
        self.map = map
        let projection = CityProjection(origin: Coordinate(latitude: 52.52, longitude: 13.405))
        self.projection = projection
        var paths: [String: Path] = [:]
        for line in map.lines {
            var path = Path()
            for piece in line.paths {
                guard let first = piece.first else { continue }
                let start = projection.point(first)
                path.move(to: CGPoint(x: start.x, y: start.y))
                for c in piece.dropFirst() {
                    let p = projection.point(c)
                    path.addLine(to: CGPoint(x: p.x, y: p.y))
                }
            }
            paths[line.name] = path
        }
        self.paths = paths
    }
}

/// A station on the offline map: its lines, and departures and trips when there is a connection.
private struct OfflineStationSheet: View {
    let station: NetworkMap.Station
    @Environment(\.bvgClient) private var client
    @Environment(AppRouter.self) private var router
    @Environment(LocationProvider.self) private var location
    @Environment(\.dismiss) private var dismiss
    @State private var stop: Place?
    @State private var looking = false
    @State private var offline = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(station.name).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 6) {
                    ForEach(station.lines, id: \.self) { name in
                        LineBadge(line: Line(name: name, product: product(for: name) ?? .tram), compact: true)
                    }
                }
                if offline {
                    Label("No connection: departures and trips need the internet. The map works without it.",
                          systemImage: "wifi.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if let stop {
                        NavigationLink {
                            StationDeparturesView(stop: stop)
                        } label: {
                            Label("Departures", systemImage: "clock")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        if let here = location.coordinate {
                            Button {
                                router.plan(from: .currentLocation(here), to: stop)
                                dismiss()
                            } label: {
                                Label("Route here", systemImage: "arrow.triangle.turn.up.right.diamond")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    } else if looking {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .task(id: station.id) { await resolve() }
        }
    }

    /// Finds the stop in the timetable, when online.
    private func resolve() async {
        looking = true
        defer { looking = false }
        do {
            let found = try await client.searchLocations(station.name, results: 5, stopsOnly: true)
            stop = found.min { a, b in
                (a.coordinate?.distance(to: station.coordinate) ?? .infinity) < (b.coordinate?.distance(to: station.coordinate) ?? .infinity)
            }
            offline = false
        } catch {
            offline = true
        }
    }
}

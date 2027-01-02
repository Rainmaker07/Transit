import MapKit
import SwiftUI
import TransitKit

/// The connection on a map of its own, to look around in: the rides, the walks as real footpaths
/// and where you are. The buttons underneath go to one part of the way.
struct ConnectionMapView: View {
    let legs: [Leg]
    /// The part to start on; the whole way when nil.
    @State var selected: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var camera: MapCameraPosition = .automatic
    /// Apple Maps' footpaths, by leg index. Until one is there its walk is a straight line.
    @State private var footpaths: [Int: MKRoute] = [:]

    var body: some View {
        NavigationStack {
            Map(position: $camera) {
                UserAnnotation()
                ForEach(Array(legs.enumerated()), id: \.offset) { index, leg in
                    let points = points(index)
                    if points.count > 1 {
                        if leg.walking {
                            MapPolyline(coordinates: points)
                                .stroke(.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [2, 8]))
                        } else {
                            MapPolyline(coordinates: points)
                                .stroke(LineColors.background(for: leg.line), lineWidth: 6)
                        }
                    }
                }
                ForEach(Array(legs.enumerated()), id: \.offset) { index, leg in
                    // Where each ride is boarded.
                    if leg.isTransit, let start = leg.origin.coordinate {
                        Marker("\(leg.line?.name ?? "") · \(leg.origin.name)", systemImage: "tram.fill", coordinate: start.cl)
                            .tint(LineColors.background(for: leg.line))
                    }
                }
                if let end = legs.last?.destination.coordinate {
                    Marker(legs.last?.destination.name ?? "", systemImage: "flag.fill", coordinate: end.cl)
                        .tint(.red)
                }
            }
            .mapStyle(.standard(showsTraffic: false))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapScaleView()
            }
            .safeAreaInset(edge: .bottom) { parts }
            .navigationTitle("Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("closeMap")
                }
            }
        }
        .onAppear { show(selected) }
        .task { await loadFootpaths() }
    }

    /// "Whole trip", then each walk and ride.
    private var parts: some View {
        VStack(spacing: 8) {
            if let index = selected, legs.indices.contains(index), legs[index].walking,
               let end = legs[index].destination.coordinate {
                Button {
                    NavigationApp.current.openWalkingDirections(to: end, name: legs[index].destination.name)
                } label: {
                    Label("Walking directions to \(legs[index].destination.name)", systemImage: "arrow.triangle.turn.up.right.circle")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glassCapsule()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    part(nil, "Whole trip", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    ForEach(legs.indices.filter { isShown($0) }, id: \.self) { index in
                        if legs[index].walking {
                            part(index, "\(legs[index].distance ?? 0) m", systemImage: "figure.walk")
                        } else {
                            part(index, legs[index].line?.name ?? "Ride", systemImage: "tram.fill")
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.bottom, 8)
    }

    private func part(_ index: Int?, _ title: String, systemImage: String) -> some View {
        Button {
            selected = index
            withAnimation { show(index) }
        } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .foregroundStyle(selected == index ? Color.white : Color.primary)
                .background(selected == index ? AnyShapeStyle(Color.blue) : AnyShapeStyle(.regularMaterial), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == index ? .isSelected : [])
    }

    /// A change on the spot has no way to show.
    private func isShown(_ index: Int) -> Bool {
        !legs[index].walking || (legs[index].distance ?? 0) > 0
    }

    private func points(_ index: Int) -> [CLLocationCoordinate2D] {
        if let footpath = footpaths[index] {
            let line = footpath.polyline
            let points = line.points()
            return (0..<line.pointCount).map { points[$0].coordinate }
        }
        return JourneyMap.route(for: legs[index])
    }

    private func show(_ index: Int?) {
        let shown = index.map { points($0) } ?? legs.indices.flatMap { points($0) }
        let mapped = shown.map { MKMapPoint($0) }
        guard let first = mapped.first else { return }
        var rect = mapped.reduce(MKMapRect(origin: first, size: MKMapSize())) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize()))
        }
        // A short walk isn't shown closer than about 250 metres across, and nothing touches the edges.
        let closest = 250 * MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        rect = rect.insetBy(dx: -max(rect.width * 0.2, (closest - rect.width) / 2),
                            dy: -max(rect.height * 0.3, (closest - rect.height) / 2))
        camera = .rect(rect)
    }

    private func loadFootpaths() async {
        for (index, leg) in legs.enumerated() where leg.walking && isShown(index) {
            guard let from = leg.origin.coordinate, let to = leg.destination.coordinate else { continue }
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.cl))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.cl))
            request.transportType = .walking
            if let response = try? await MKDirections(request: request).calculate() {
                footpaths[index] = response.routes.first
            }
        }
        // The footpath may reach further than the straight line did.
        if let selected { show(selected) }
    }
}

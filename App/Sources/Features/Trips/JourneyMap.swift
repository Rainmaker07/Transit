import MapKit
import SwiftUI
import TransitKit

/// The route of a connection or a single run on the map.
struct JourneyMap: View {
    let legs: [Leg]
    /// At the top of a page that can be pulled down, `height + overhang` tall.
    var reachesUp = false
    /// When set, the map is a picture to tap: this opens the one to look around in.
    var onOpen: (() -> Void)?
    /// The part seen at the top of the page.
    static let height: CGFloat = 260
    /// How far it reaches above the screen, unseen until the page is pulled down.
    static let overhang: CGFloat = 340
    @State private var camera: MapCameraPosition = .automatic

    var body: some View {
        GeometryReader { proxy in
            map
                .onChange(of: view(width: proxy.size.width), initial: true) { _, view in
                    if let view { camera = .rect(view.rect) }
                }
        }
    }

    /// What the map shows, comparable so that it only moves when the route or the width changes.
    private struct Visible: Equatable {
        var x, y, width, height: Double
        var rect: MKMapRect { MKMapRect(x: x, y: y, width: width, height: height) }
    }

    /// The whole route in the part that is seen, between the status bar and the card.
    private func view(width: CGFloat) -> Visible? {
        let points = legs.flatMap(Self.route).map { MKMapPoint($0) }
        guard reachesUp, width > 100, let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max(), let middle = points.first else { return nil }
        let side = 45.0, above = 64.0, below = 36.0
        // Map units per point on the screen; a very short way isn't shown closer than about 600 metres across.
        let closest = 600 * MKMapPointsPerMeterAtLatitude(middle.coordinate.latitude) / width
        let scale = max((right - left) / (width - 2 * side), (bottom - top) / (Self.height - above - below), closest)
        let whole = Self.height + Self.overhang
        let centre = Self.overhang + above + (Self.height - above - below) / 2
        return Visible(x: (left + right) / 2 - width / 2 * scale, y: (top + bottom) / 2 - centre * scale,
                       width: width * scale, height: whole * scale)
    }

    private var map: some View {
        Map(position: $camera, interactionModes: onOpen == nil ? .all : []) {
            ForEach(Array(legs.enumerated()), id: \.offset) { _, leg in
                let points = Self.route(for: leg)
                if points.count > 1 {
                    if leg.walking {
                        MapPolyline(coordinates: points)
                            .stroke(.gray, style: StrokeStyle(lineWidth: 3, dash: [4, 4]))
                    } else {
                        MapPolyline(coordinates: points)
                            .stroke(LineColors.background(for: leg.line), lineWidth: 6)
                    }
                }
            }
            if let start = legs.first?.origin.coordinate {
                Marker(legs.first?.origin.name ?? "", systemImage: "circle.fill", coordinate: start.cl)
                    .tint(.blue)
            }
            if let end = legs.last?.destination.coordinate {
                Marker(legs.last?.destination.name ?? "", systemImage: "flag.fill", coordinate: end.cl)
                    .tint(.red)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
        .overlay {
            if let onOpen {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: onOpen)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let onOpen {
                Button(action: onOpen) {
                    Label("Full map", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassCapsule()
                }
                .buttonStyle(.plain)
                .padding(8)
                // The card underneath reaches up over the map.
                .padding(.bottom, reachesUp ? 30 : 0)
                .accessibilityIdentifier("openFullMap")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let end = legs.last?.destination.coordinate {
                Button {
                    NavigationApp.current.openWalkingDirections(to: end, name: legs.last?.destination.name ?? "Destination", mode: .transit)
                } label: {
                    Label("Open in \(NavigationApp.current.name)", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassCapsule()
                }
                .buttonStyle(.plain)
                .padding(8)
                .padding(.bottom, reachesUp ? 30 : 0)
                .accessibilityIdentifier("openInMaps")
            }
        }
    }

    static func route(for leg: Leg) -> [CLLocationCoordinate2D] {
        if let polyline = leg.polyline, polyline.count > 1 { return polyline.map(\.cl) }
        if let stopovers = leg.stopovers {
            let points = stopovers.compactMap(\.stop.coordinate).map(\.cl)
            if points.count > 1 { return points }
        }
        return [leg.origin.coordinate, leg.destination.coordinate].compactMap { $0?.cl }
    }
}

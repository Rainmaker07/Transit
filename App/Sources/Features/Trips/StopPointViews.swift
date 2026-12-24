import MapKit
import SwiftUI
import TransitKit

/// The bus and tram stopping points bundled with the app.
enum StopPositions {
    static let index: StopPositionIndex = {
        guard let url = Bundle.main.url(forResource: "stop_positions", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let index = try? StopPositionIndex.load(from: data) else { return StopPositionIndex(positions: []) }
        return index
    }()
}

/// "Board at Stop B · Schloßstr." under a bus or tram ride, shown when the stopping points have
/// letters. With the road-side setting on, it also says which side of the road the stop is on.
struct StopPointLabel: View {
    var advice: StopPointAdvice?
    let line: String
    var side: RoadSide?

    private var lettered: Bool { advice?.position.label != nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "signpost.right.fill").foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 1) {
                if let advice, lettered {
                    Text("Board at \(advice.summary)").font(.caption.weight(.bold))
                    if advice.others > 0 {
                        Text("This stop has \(advice.others + 1) stopping points; the \(line) leaves from this one.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let side {
                        Text("\(side.headline). \(side.detail)").font(.caption2).foregroundStyle(.secondary)
                    }
                } else if let side {
                    Text("Board \(side.headline.lowercased())").font(.caption.weight(.bold))
                    Text(side.detail).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let advice {
                Button {
                    StopChangeCard.openWalkingDirections(to: advice.position.coordinate, name: advice.position.title)
                } label: {
                    Image(systemName: "map")
                }
                .font(.caption)
                .accessibilityLabel("Show in Maps")
            }
        }
        .accessibilityIdentifier("stopPointLabel")
    }
}

/// Getting to a bus or tram that leaves from a different spot: which stopping point, how far, which
/// way, on a small map from where the last ride ends.
struct StopChangeCard: View {
    let change: StopChange
    let speed: WalkingSpeed
    /// Opens the exit editor for the platform the walk starts from, when one is known.
    var addExit: (() -> Void)?
    /// The real footpath from Apple Maps, once it has loaded. Until then (or when Maps has no
    /// route) the card shows a dashed straight line and an estimate.
    @State private var route: MKRoute?

    private var metres: Double { route?.distance ?? change.metres * 1.3 }
    private var minutes: Int { max(1, Int((speed.duration(forMeters: metres) / 60).rounded())) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(headline).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "figure.walk.motion").foregroundStyle(.blue)
            }
            .font(.caption.weight(.bold))
            Button {
                Self.openWalkingDirections(to: change.to.position.coordinate, name: "\(change.line) · \(change.to.position.title)")
            } label: {
                Map(position: .constant(.rect(rect)), interactionModes: []) {
                    Annotation("", coordinate: change.from.cl) {
                        Circle().fill(.gray).frame(width: 12, height: 12).overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                    Annotation(change.to.position.label ?? change.line, coordinate: change.to.position.coordinate.cl) {
                        Text(change.to.position.label ?? change.line)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 5))
                    }
                    // The sign says it already.
                    .annotationTitles(.hidden)
                    if let route {
                        MapPolyline(route.polyline).stroke(.blue, lineWidth: 4)
                    } else {
                        MapPolyline(coordinates: [change.from.cl, change.to.position.coordinate.cl])
                            .stroke(.blue, style: StrokeStyle(lineWidth: 3, dash: [4, 4]))
                    }
                }
                .id(route == nil)
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .frame(height: 130)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .allowsHitTesting(false)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .blue)
                            .padding(6)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open walking directions")
            Button {
                Self.openWalkingDirections(to: change.to.position.coordinate, name: "\(change.line) · \(change.to.position.title)")
            } label: {
                Label("Walking directions", systemImage: "arrow.triangle.turn.up.right.circle")
            }
            .font(.caption.weight(.semibold))
            if let addExit, change.metres > 120 {
                Button(action: addExit) {
                    Label("Is there an exit closer to this stop? Add it", systemImage: "door.left.hand.open")
                        .font(.caption)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("addCloserExit")
            }
        }
        .padding(10)
        .background(.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("stopChange")
        .task(id: change.to.position.coordinate.latitude) { await loadRoute() }
    }

    private func loadRoute() async {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: change.from.cl))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: change.to.position.coordinate.cl))
        request.transportType = .walking
        if let response = try? await MKDirections(request: request).calculate() {
            route = response.routes.first
        }
    }

    /// "Walk about 2 min (150 m) north-east to Stop B · Schloßstr. for the 186."
    private var headline: String {
        let place = change.to.summary.isEmpty ? "the stop" : change.to.summary
        return "Walk about \(minutes) min (\(Int((metres / 10).rounded()) * 10) m) \(change.direction) to \(place) for the \(change.line)."
    }

    private var rect: MKMapRect {
        if let route {
            let box = route.polyline.boundingMapRect
            let pad = max(box.width, box.height) * 0.25 + 40
            return box.insetBy(dx: -pad, dy: -pad)
        }
        let a = MKMapPoint(change.from.cl), b = MKMapPoint(change.to.position.coordinate.cl)
        let rect = MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        let pad = max(rect.width, rect.height) * 0.6 + 200
        return rect.insetBy(dx: -pad, dy: -pad)
    }

    static func openWalkingDirections(to coordinate: Coordinate, name: String) {
        NavigationApp.current.openWalkingDirections(to: coordinate, name: name)
    }
}

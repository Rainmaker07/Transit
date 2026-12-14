import CoreLocation
import MapKit
import SwiftUI
import TransitKit

/// The walking route from the user to a place, from Apple Maps: its real distance and time.
struct WalkRoute: Equatable, Sendable {
    var minutes: Int
    var metres: Int

    private static var cache: [String: (route: WalkRoute, at: Date)] = [:]

    static func between(_ from: Coordinate, _ to: Coordinate) async -> WalkRoute? {
        // Same cell (about 25 m) and destination: reuse for five minutes.
        let key = String(format: "%.4f,%.4f>%.5f,%.5f", from.latitude, from.longitude, to.latitude, to.longitude)
        if let hit = cache[key], Date.now.timeIntervalSince(hit.at) < 300 { return hit.route }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: from.latitude, longitude: from.longitude)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: to.latitude, longitude: to.longitude)))
        request.transportType = .walking
        guard let route = try? await MKDirections(request: request).calculate().routes.first else { return nil }
        let result = WalkRoute(minutes: max(1, Int((route.expectedTravelTime / 60).rounded())), metres: Int(route.distance.rounded()))
        cache[key] = (result, .now)
        return result
    }

    var distanceText: String {
        metres >= 1000 ? String(format: "%.1f km", Double(metres) / 1000) : "\(metres / 10 * 10) m"
    }
}

/// A small "5 min walk from here" pill for a station.
struct WalkPill: View {
    let to: Place
    @Environment(LocationProvider.self) private var location
    @State private var route: WalkRoute?

    var body: some View {
        Group {
            if let route {
                Label(route.metres < 60 ? "You're here" : "\(route.minutes) min walk · \(route.distanceText)",
                      systemImage: route.metres < 60 ? "mappin" : "figure.walk")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.thinMaterial, in: Capsule())
                    .fixedSize()
                    .accessibilityLabel("\(route.minutes) minute walk from here, \(route.distanceText)")
            }
        }
        .task(id: key) {
            guard let here = location.coordinate, let target = to.coordinate else { route = nil; return }
            route = await WalkRoute.between(here, target)
        }
    }

    private var key: String {
        let c = location.coordinate
        return "\(to.id)|\(c.map { String(format: "%.4f,%.4f", $0.latitude, $0.longitude) } ?? "")"
    }
}

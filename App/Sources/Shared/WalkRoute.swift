import CoreLocation
import MapKit
import SwiftUI
import TransitKit

/// The walking route from the user to a place, from Apple Maps: its real distance and time.
struct WalkRoute: Equatable, Sendable {
    /// Apple's walking time in seconds, which assumes an average pace.
    var seconds: Double
    var metres: Int

    /// The pace Apple Maps walking times are based on, in km/h.
    static let appleKmh = 5.0

    /// Apple's time (with its detours and crossings) scaled to the user's usual pace.
    func minutes(at speed: WalkingSpeed) -> Int {
        max(1, Int((seconds / 60 * Self.appleKmh / speed.kmh).rounded()))
    }

    /// Routes asked for lately; several screens can ask at once, so it is locked.
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: (route: WalkRoute, at: Date)] = [:]
        subscript(key: String) -> (route: WalkRoute, at: Date)? {
            get { lock.withLock { entries[key] } }
            set { lock.withLock { entries[key] = newValue } }
        }
    }

    private static let cache = Cache()

    static func between(_ from: Coordinate, _ to: Coordinate) async -> WalkRoute? {
        // Same cell (about 25 m) and destination: reuse for five minutes.
        let key = String(format: "%.4f,%.4f>%.5f,%.5f", from.latitude, from.longitude, to.latitude, to.longitude)
        if let hit = cache[key], Date.now.timeIntervalSince(hit.at) < 300 { return hit.route }
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: from.latitude, longitude: from.longitude)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: to.latitude, longitude: to.longitude)))
        request.transportType = .walking
        guard let route = try? await MKDirections(request: request).calculate().routes.first else { return nil }
        let result = WalkRoute(seconds: route.expectedTravelTime, metres: Int(route.distance.rounded()))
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
    @Environment(WalkingStore.self) private var walking
    @State private var route: WalkRoute?

    var body: some View {
        Group {
            if let route {
                let minutes = route.minutes(at: walking.speed)
                Label(route.metres < 60 ? "You're here" : "\(minutes) min walk · \(route.distanceText)",
                      systemImage: route.metres < 60 ? "mappin" : "figure.walk")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.thinMaterial, in: Capsule())
                    .fixedSize()
                    .accessibilityLabel("\(minutes) minute walk from here, \(route.distanceText)")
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

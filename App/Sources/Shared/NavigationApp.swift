import MapKit
import SwiftUI
import TransitKit

/// Which maps app opens for walking directions.
enum NavigationApp: String, CaseIterable, Identifiable {
    case apple, google
    var id: String { rawValue }

    static let key = "navigationApp"

    var name: String { self == .apple ? "Apple Maps" : "Google Maps" }

    static var current: NavigationApp {
        NavigationApp(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .apple
    }

    enum Mode { case walking, transit }

    /// Directions to `coordinate`. Google Maps opens its app when installed, else the web page.
    @MainActor func openWalkingDirections(to coordinate: Coordinate, name: String, mode: Mode = .walking) {
        switch self {
        case .apple:
            let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)))
            item.name = name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode == .walking ? MKLaunchOptionsDirectionsModeWalking : MKLaunchOptionsDirectionsModeTransit])
        case .google:
            var components = URLComponents(string: "https://www.google.com/maps/dir/")!
            components.queryItems = [
                .init(name: "api", value: "1"),
                .init(name: "destination", value: "\(coordinate.latitude),\(coordinate.longitude)"),
                .init(name: "travelmode", value: mode == .walking ? "walking" : "transit"),
            ]
            if let url = components.url { UIApplication.shared.open(url) }
        }
    }
}

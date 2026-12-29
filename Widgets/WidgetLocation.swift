import CoreLocation
import TransitKit

/// Where the phone is, for a widget: allowed when the user let Flink see the location while in use
/// and hasn't kept it from its widgets.
@MainActor
final class WidgetLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// Nil when widgets may not see the location, or there is none.
    func current() async -> Coordinate? {
        guard manager.isAuthorizedForWidgetUpdates else { return nil }
        if manager.location.map({ $0.timestamp < .now.addingTimeInterval(-3 * 60) }) ?? true {
            await withCheckedContinuation { continuation in
                waiting = continuation
                manager.requestLocation()
                // A widget has little time: an older position will do then.
                Task {
                    try? await Task.sleep(for: .seconds(6))
                    finish()
                }
            }
        }
        return manager.location.map { Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
    }

    private func finish() {
        waiting?.resume()
        waiting = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { finish() }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish() }
}

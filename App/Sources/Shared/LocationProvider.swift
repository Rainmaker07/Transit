import CoreLocation
import Observation
import TransitKit

@MainActor
@Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var coordinate: Coordinate?
    /// When `coordinate` was measured.
    private(set) var updatedAt: Date?
    private(set) var authorization: CLAuthorizationStatus
    @ObservationIgnored private var accuracy = Double.infinity
    @ObservationIgnored private var timeout: Task<Void, Never>?
    /// Indoors a position may never get accurate; don't search for ever.
    private static let longestSearch: Double = 30

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 25
    }

    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    func request() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            // Brief updates rather than requestLocation, which can give up before a fresh fix:
            // stopped again once a position is accurate enough.
            start()
        default: break
        }
    }

    /// Where the user is now: the last position when it is recent, else a new one, waited for briefly.
    func current(maxAge: TimeInterval = 60, wait: TimeInterval = 4) async -> Coordinate? {
        if let updatedAt, Date.now.timeIntervalSince(updatedAt) < maxAge { return coordinate }
        guard isAuthorized else { return coordinate }
        let asked = Date.now
        start()
        while Date.now.timeIntervalSince(asked) < wait, !Task.isCancelled {
            if let updatedAt, updatedAt >= asked { break }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return coordinate
    }

    private func start() {
        manager.startUpdatingLocation()
        timeout?.cancel()
        timeout = Task {
            try? await Task.sleep(for: .seconds(Self.longestSearch))
            guard !Task.isCancelled else { return }
            manager.stopUpdatingLocation()
        }
    }

    private func take(_ new: Coordinate, accuracy: Double) {
        // A rough fix from a phone mast doesn't replace a good one from a moment ago.
        let isRecent = updatedAt.map { Date.now.timeIntervalSince($0) < 30 } ?? false
        if !(isRecent && accuracy > 100 && accuracy > self.accuracy * 2) {
            if coordinate != new { coordinate = new }
            updatedAt = .now
            self.accuracy = accuracy
        }
        // Good enough, or as good as it gets with "Precise Location" off: stop draining the battery until the next request.
        if accuracy <= 100 || manager.accuracyAuthorization == .reducedAccuracy {
            manager.stopUpdatingLocation()
            timeout?.cancel()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                self.start()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // A negative accuracy marks a position that isn't valid.
        guard let last = locations.last(where: { $0.horizontalAccuracy >= 0 }) else { return }
        let coordinate = Coordinate(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude)
        let accuracy = last.horizontalAccuracy
        Task { @MainActor in self.take(coordinate, accuracy: accuracy) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

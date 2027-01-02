import CoreLocation
import TransitKit

/// The street address of a point, for naming where a trip started or ended.
enum AddressLookup {
    static func address(for point: Coordinate) async -> String? {
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        let street = [mark.thoroughfare, mark.subThoroughfare].compactMap { $0 }.joined(separator: " ")
        let main = street.isEmpty ? (mark.name ?? "") : street
        guard !main.isEmpty else { return nil }
        if let area = mark.subLocality, !area.isEmpty { return ShortName.withoutCity("\(main), \(area)") }
        return main
    }
}

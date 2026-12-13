import Foundation
import TransitKit

extension BusLineList {
    /// The list bundled with the app; empty if it can't be read.
    static let bundled: BusLineList? = {
        guard let url = Bundle.main.url(forResource: "bus_lines", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return BusLineList.load(from: data)
    }()
}

extension TravelProgress {
    /// Progress over the taken trips, with the network and bus lines bundled with the app.
    static func current(trips: [TakenTrip]) -> TravelProgress {
        TravelProgress(trips: trips, map: OfflineNetwork.shared?.map, busLines: BusLineList.bundled?.lines ?? [])
    }
}

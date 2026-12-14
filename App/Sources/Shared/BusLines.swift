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

extension BusNetwork {
    /// Stops and ends of bus and ferry lines, bundled with the app; nil until the importer has run.
    static let bundled: BusNetwork? = {
        guard let url = Bundle.main.url(forResource: "bus_network", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return BusNetwork.load(from: data)
    }()
}

extension EscalatorIndex {
    /// Escalator positions bundled with the app.
    static let bundled: EscalatorIndex? = {
        guard let url = Bundle.main.url(forResource: "escalators", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return EscalatorIndex.load(from: data)
    }()
}

extension TravelProgress {
    /// Progress over the taken trips, with the network and bus lines bundled with the app.
    static func current(trips: [TakenTrip]) -> TravelProgress {
        TravelProgress(trips: trips, map: OfflineNetwork.shared?.map, busLines: BusLineList.bundled?.lines ?? [], busNetwork: BusNetwork.bundled)
    }
}

extension LocalStopLines {
    /// Lines at stops from the bundled S-Bahn, U-Bahn, tram, bus and ferry data, for the station search.
    static let bundled = LocalStopLines(rail: OfflineNetwork.shared?.map, bus: BusNetwork.bundled)
}

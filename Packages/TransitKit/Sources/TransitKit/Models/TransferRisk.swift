import Foundation

/// A connection whose change the live times just miss: the next vehicle is due to leave a minute
/// or two before the one you are on arrives. The timetable drops such connections, but the next
/// vehicle may be late too, so Flink keeps them as an option and says so.
public struct TransferRisk: Hashable, Sendable {
    public var stop: String
    public var arriving: Line?
    public var leaving: Line?
    /// Seconds by which the arrival is after the departure, by the live times.
    public var lateBy: Int
    /// The connection this one was made from, which has the same start and change but a later
    /// vehicle after it.
    public var baseJourneyId: String

    /// "The S2 at Priesterweg leaves about 1 min before the M19 arrives. It works only if the S2 is late."
    public var message: String {
        let gap = lateBy < 60 ? "less than a minute" : "about \(Int((Double(lateBy) / 60).rounded())) min"
        let leaves = leaving?.name ?? "next vehicle"
        let comes = arriving?.name ?? "your vehicle"
        return "Might not work: the \(leaves) at \(stop) is due \(gap) before the \(comes) arrives. It works if the \(leaves) is late."
    }
}

public enum TransferRisks {
    /// A change counts when the arrival is after the departure by at most this long.
    public static let window: TimeInterval = 120

    /// Connections made of the first part of one connection (up to a change) and the rest of
    /// another from the same stop, where the live times miss the change by up to two minutes but
    /// the timetable planned it, and which get there earlier than the connection they came from.
    public static func nearMisses(in journeys: [Journey], limit: Int = 3) -> [Journey] {
        var found: [Journey] = []
        var seen = Set<String>()
        for first in journeys where first.transferRisk == nil && first.stays.isEmpty {
            let rides = first.legs.indices.filter { first.legs[$0].isTransit }
            // A change needs a ride after this one.
            for (position, index) in rides.enumerated() where position < rides.count - 1 {
                let arriving = first.legs[index]
                guard !arriving.cancelled, let arrives = arriving.arrival ?? arriving.plannedArrival else { continue }
                let plannedArrives = arriving.plannedArrival ?? arrives
                let nextOfFirst = first.legs[rides[position + 1]]
                for second in journeys where second.id != first.id && second.transferRisk == nil && second.stays.isEmpty {
                    for j in second.legs.indices {
                        let leaving = second.legs[j]
                        guard leaving.isTransit, !leaving.cancelled, leaving.tripId != nextOfFirst.tripId,
                              sameStop(arriving.destination, leaving.origin),
                              let leaves = leaving.departure ?? leaving.plannedDeparture else { continue }
                        let plannedLeaves = leaving.plannedDeparture ?? leaves
                        let late = arrives.timeIntervalSince(leaves)
                        guard late > 0, late <= window, plannedArrives <= plannedLeaves else { continue }
                        var composed = Journey(legs: Array(first.legs[...index]) + Array(second.legs[j...]))
                        guard let end = composed.arrival, let base = first.arrival, end < base else { continue }
                        composed.transferRisk = TransferRisk(
                            stop: StationName.display(arriving.destination.name), arriving: arriving.line,
                            leaving: leaving.line, lateBy: Int(late), baseJourneyId: first.id)
                        guard seen.insert(composed.id).inserted else { continue }
                        found.append(composed)
                    }
                }
            }
        }
        return Array(found.sorted { ($0.arrival ?? .distantFuture) < ($1.arrival ?? .distantFuture) }.prefix(limit))
    }

    private static func sameStop(_ a: Place, _ b: Place) -> Bool {
        a.id == b.id || StationName.key(a.name) == StationName.key(b.name)
    }
}

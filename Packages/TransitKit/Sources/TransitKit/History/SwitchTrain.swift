import Foundation

extension TakenLeg {
    /// Another stop to get on or off at: drops everything that was recorded for the old one, so that none
    /// of it is counted for a ride that wasn't taken. The train itself stays the same.
    public mutating func forgetOldStop(isStart: Bool) {
        rideDistance = nil
        route = nil
        passed = nil
        if isStart {
            originPoint = nil
            plannedDeparture = nil
            departureDelay = nil
            cancelledBefore = nil
        } else {
            destinationPoint = nil
            plannedArrival = nil
            arrivalDelay = nil
            endedEarly = nil
            platformId = nil
            exitId = nil
            exitName = nil
            section = nil
            preferenceKey = nil
        }
    }

    /// Moves a ride to another run of the same line: the train that was really taken. Needs the run's
    /// stops to find where it reaches the leg's destination; returns false when it never does.
    /// Times, delays, platform and direction come from the run; the old route and passed stops
    /// belonged to the other train, so they are replaced by the new run's.
    @discardableResult
    public mutating func switchTo(departure: Departure, run: Leg) -> Bool {
        guard let stops = run.stopovers, !stops.isEmpty else { return false }
        func matches(_ stop: Place, _ id: String?, _ name: String) -> Bool {
            if let id, !id.isEmpty { return StopID.same(stop.id, id) }
            return stop.name == name
        }
        guard let start = stops.firstIndex(where: { matches($0.stop, originId, origin) }),
              let end = stops[(start + 1)...].firstIndex(where: { matches($0.stop, destinationId, destination) })
        else { return false }
        let from = stops[start], to = stops[end]
        guard let plannedDeparture = departure.plannedWhen ?? departure.when ?? from.plannedDeparture,
              let plannedArrival = to.plannedArrival ?? to.arrival else { return false }
        self.plannedDeparture = plannedDeparture
        self.plannedArrival = plannedArrival
        self.departure = departure.when ?? plannedDeparture
        self.arrival = to.arrival ?? plannedArrival
        departureDelay = departure.delay
        arrivalDelay = to.arrivalDelay
        cancelled = departure.cancelled ? true : nil
        tripId = departure.tripId
        if let direction = departure.direction { self.direction = direction }
        passed = stops[start...end].map(\.stop.name)
        route = nil
        rideDistance = nil
        endedEarly = nil
        platformId = nil
        exitId = nil
        exitName = nil
        section = nil
        return true
    }
}

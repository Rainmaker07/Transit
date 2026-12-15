import Foundation

/// A departure that was cancelled while the user was waiting at the stop they boarded at.
public struct CancelledDeparture: Codable, Hashable, Sendable {
    public var plannedTime: Date
    public var direction: String?

    public init(plannedTime: Date, direction: String?) {
        self.plannedTime = plannedTime
        self.direction = direction
    }
}

/// Where a vehicle run ended early, e.g. a train planned to Wittenau that stopped at Osloer Straße.
public struct EarlyEnd: Codable, Hashable, Sendable {
    public var endedAt: String
    public var plannedEnd: String

    public init(endedAt: String, plannedEnd: String) {
        self.endedAt = endedAt
        self.plannedEnd = plannedEnd
    }
}

public enum RideDisruptions {
    /// The run ended early at the stop the user got off at, or before it. A run that went on past
    /// their stop doesn't count: it didn't end early for them. The timetable marks the stops that
    /// are no longer served as cancelled.
    public static func earlyEnd(stopovers: [Stopover]?, destinationId: String?, destinationName: String) -> EarlyEnd? {
        guard let stopovers, stopovers.count >= 2, let planned = stopovers.last?.stop.name,
              let lastRunning = stopovers.lastIndex(where: { !$0.cancelled }),
              lastRunning < stopovers.count - 1 else { return nil }
        // Only a stretch of cancelled stops at the end counts, not one skipped stop in the middle.
        guard stopovers[(lastRunning + 1)...].allSatisfy(\.cancelled) else { return nil }
        let key = StationName.key(destinationName)
        let wanted = destinationId.map(StopID.normalize)
        guard let mine = stopovers.lastIndex(where: { stop in
            (wanted != nil && StopID.normalize(stop.stop.id) == wanted) || StationName.key(stop.stop.name) == key
        }) else { return nil }
        guard lastRunning <= mine else { return nil }
        return EarlyEnd(endedAt: stopovers[lastRunning].stop.name, plannedEnd: planned)
    }

    /// Cancelled departures of the same line and direction at the stop the user boarded at, that
    /// the user could have taken: planned after they got there and before the one they took.
    public static func cancelledConnections(departures: [Departure], lineName: String, direction: String?,
                                            arrivedAtStop: Date, tookDeparture: Date) -> [CancelledDeparture] {
        let line = LearnedRoutes.lineKey(lineName)
        let towards = direction.map { StationName.key(StationName.display($0)) }
        return departures.compactMap { departure -> CancelledDeparture? in
            guard departure.cancelled, let planned = departure.plannedWhen ?? departure.when,
                  LearnedRoutes.lineKey(departure.line?.name) == line,
                  planned >= arrivedAtStop.addingTimeInterval(-60), planned < tookDeparture else { return nil }
            if let towards, let other = departure.direction, StationName.key(StationName.display(other)) != towards { return nil }
            return CancelledDeparture(plannedTime: planned, direction: departure.direction)
        }
        .sorted { $0.plannedTime < $1.plannedTime }
    }
}

/// One entry of the overview of disruptions on the user's trips.
public struct DisruptionRecord: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The vehicle ended early. Where, and where it was planned to go.
        case endedEarly(at: String, planned: String)
        /// A departure was cancelled and the user left later. Seconds waited longer than planned.
        case cancelledConnection(planned: Date, waited: TimeInterval)
    }

    public var id: String
    public var tripId: UUID
    public var date: Date
    public var lineName: String
    public var product: Product?
    public var station: String
    public var kind: Kind
}

public enum DisruptionLog {
    public static func records(_ trips: [TakenTrip]) -> [DisruptionRecord] {
        var result: [DisruptionRecord] = []
        for trip in trips {
            for (index, ride) in trip.legs.enumerated() where ride.isTransit {
                guard let line = ride.lineName else { continue }
                let date = ride.plannedDeparture ?? ride.departure ?? trip.departure
                if let early = ride.endedEarly {
                    result.append(DisruptionRecord(id: "\(trip.id.uuidString)-\(index)-end", tripId: trip.id, date: date, lineName: line,
                                                   product: ride.product, station: early.endedAt,
                                                   kind: .endedEarly(at: early.endedAt, planned: early.plannedEnd)))
                }
                for missed in ride.cancelledBefore ?? [] {
                    let waited = max(0, (ride.departure ?? date).timeIntervalSince(missed.plannedTime))
                    result.append(DisruptionRecord(id: "\(trip.id.uuidString)-\(index)-\(Int(missed.plannedTime.timeIntervalSince1970))",
                                                   tripId: trip.id, date: missed.plannedTime, lineName: line, product: ride.product,
                                                   station: ride.origin, kind: .cancelledConnection(planned: missed.plannedTime, waited: waited)))
                }
            }
        }
        return result.sorted { $0.date > $1.date }
    }

    public struct LineSummary: Identifiable, Hashable, Sendable {
        public var lineName: String
        public var product: Product?
        public var endedEarly: Int
        public var cancelled: Int
        public var waited: TimeInterval
        public var id: String { lineName }
    }

    /// Per line, the lines with most incidents first.
    public static func summary(_ records: [DisruptionRecord]) -> [LineSummary] {
        var byLine: [String: LineSummary] = [:]
        for record in records {
            var entry = byLine[record.lineName] ?? LineSummary(lineName: record.lineName, product: record.product, endedEarly: 0, cancelled: 0, waited: 0)
            switch record.kind {
            case .endedEarly: entry.endedEarly += 1
            case .cancelledConnection(_, let waited): entry.cancelled += 1; entry.waited += waited
            }
            byLine[record.lineName] = entry
        }
        return byLine.values.sorted {
            ($0.endedEarly + $0.cancelled, $1.lineName) > ($1.endedEarly + $1.cancelled, $0.lineName)
        }
    }
}

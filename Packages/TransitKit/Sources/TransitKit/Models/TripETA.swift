import Foundation

/// A short message for someone waiting for you: where you are on the connection and when you will arrive.
public enum TripETA {
    public static func message(for journey: Journey, now: Date = .now, timeZone: TimeZone = .current) -> String {
        guard let last = journey.legs.last, let first = journey.legs.first else { return "" }
        let destination = last.destination.name
        let clock = DateFormatter()
        // Without it the phone's 12-hour setting changes the format.
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "H:mm"
        clock.timeZone = timeZone
        func time(_ date: Date?) -> String { date.map { clock.string(from: $0) } ?? "?" }

        let arrival = last.arrival ?? last.plannedArrival
        if let arrival, now >= arrival { return "I have arrived at \(destination)." }

        var late = ""
        if let delay = last.arrivalDelay, delay >= 60 {
            late = " (\(Int((Double(delay) / 60).rounded())) min late)"
        }
        let arrives = "around \(time(arrival))\(late)"

        if let start = first.departure ?? first.plannedDeparture, now < start {
            return "I leave at \(time(start)) and should be at \(destination) \(arrives)."
        }
        if let ride = journey.legs.first(where: { leg in
            guard leg.isTransit, let departs = leg.departure ?? leg.plannedDeparture, let arrives = leg.arrival ?? leg.plannedArrival
            else { return false }
            return departs <= now && now < arrives
        }), let line = ride.line?.name {
            let towards = ride.direction.map { " towards \($0)" } ?? ""
            return "I'm on the \(line)\(towards) and should be at \(destination) \(arrives)."
        }
        return "I'm on my way to \(destination) and should be there \(arrives)."
    }
}

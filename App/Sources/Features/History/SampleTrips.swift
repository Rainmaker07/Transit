#if DEBUG
import Foundation
import TransitKit

/// Made-up trips for screenshots: started with "-sampleTrips", the app shows these and leaves the user's file alone.
enum SampleTrips {
    static func make(now: Date = .now, calendar: Calendar = .current) -> [TakenTrip] {
        let today = calendar.startOfDay(for: now)
        var trips: [TakenTrip] = []
        for back in 0..<75 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let weekend = calendar.isDateInWeekend(day)
            if weekend {
                if back % 3 == 0 {
                    trips.append(trip(day, 13, 20, [
                        walk("Home", "S Marienfelde", 7),
                        ride("S2", .suburban, "S Marienfelde", "S+U Potsdamer Platz", 22, "S Bernau", 14),
                        ride("U2", .subway, "S+U Potsdamer Platz", "U Eberswalder Str.", 21, "S+U Pankow", 0),
                        ride("M10", .tram, "U Eberswalder Str.", "S+U Warschauer Str.", 13, "S+U Warschauer Str.", 2),
                        walk("S+U Warschauer Str.", "Boxhagener Platz", 5),
                    ]))
                }
                continue
            }
            if back % 5 == 4 { continue }
            trips.append(trip(day, 8, 4 + back % 20, [
                ride("181", .bus, "Britzer Damm/Tempelhofer Weg", "U Walther-Schreiber-Platz", 18, "U Walther-Schreiber-Platz", back % 7),
                ride("U9", .subway, "U Walther-Schreiber-Platz", "S+U Zoologischer Garten", 11, "U Osloer Str.", back % 3),
            ]))
            trips.append(trip(day, 17, 10 + back % 30, [
                ride("U9", .subway, "S+U Zoologischer Garten", "U Walther-Schreiber-Platz", 11, "S+U Rathaus Steglitz", back % 4),
            ]))
            if back % 6 == 0 {
                trips.append(trip(day, 20, 15, [
                    ride("S1", .suburban, "S+U Rathaus Steglitz", "S+U Friedrichstr.", 21, "S Oranienburg", 6),
                    ride("U6", .subway, "S+U Friedrichstr.", "U Seestr.", 9, "U Alt-Tegel", 0),
                ]))
            }
        }
        return trips.filter { $0.departure < now }.sorted { $0.departure > $1.departure }
    }

    private static func walk(_ from: String, _ to: String, _ minutes: Int) -> (TakenLeg, Int) {
        var leg = TakenLeg(lineName: nil, product: nil, origin: from, destination: to, departure: nil, arrival: nil, walking: true)
        leg.distance = minutes * 75
        return (leg, minutes)
    }

    private static func ride(_ line: String, _ product: Product, _ from: String, _ to: String, _ minutes: Int,
                             _ direction: String, _ late: Int) -> (TakenLeg, Int) {
        var leg = TakenLeg(lineName: line, product: product, origin: from, destination: to, departure: nil, arrival: nil)
        leg.direction = direction
        leg.arrivalDelay = late * 60
        leg.rideDistance = minutes * 520
        return (leg, minutes)
    }

    private static func trip(_ day: Date, _ hour: Int, _ minute: Int, _ legs: [(TakenLeg, Int)]) -> TakenTrip {
        let start = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        var at = start
        let timed = legs.map { leg, minutes -> TakenLeg in
            var leg = leg
            leg.departure = at
            at = at.addingTimeInterval(Double(minutes) * 60)
            leg.arrival = at
            return leg
        }
        let place = Place(kind: .stop, id: "sample", name: legs[0].0.origin)
        var trip = TakenTrip(journey: Journey(legs: [Leg(origin: place, destination: place)]))
        trip.legs = timed
        trip.refreshSummary()
        trip.arrival = at
        trip.delaysSettled = true
        return trip
    }
}
#endif

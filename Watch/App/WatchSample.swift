#if DEBUG
import SwiftUI
import TransitKit

/// Screens with sample content, for the screenshots CI makes: launch with `-sample home`, for example.
@MainActor
enum WatchSample {
    static var requested: String? { UserDefaults.standard.string(forKey: "sample") }

    private static let hermannplatz = Place(kind: .stop, id: "900078101", name: "U Hermannplatz")
    private static let alex = Place(kind: .stop, id: "900100003", name: "S+U Alexanderplatz")
    private static let ostkreuz = Place(kind: .stop, id: "900120003", name: "S Ostkreuz")

    private static func journey(in minutes: Double, token: String) -> Journey {
        let start = Date.now.addingTimeInterval(minutes * 60 + 20)
        func at(_ minute: Double) -> Date { start.addingTimeInterval(minute * 60) }
        var first = Leg(origin: hermannplatz, destination: alex, departure: at(0), arrival: at(11), line: Line(name: "U8", product: .subway),
                        direction: "Wittenau")
        first.departurePlatform = "1"
        var second = Leg(origin: alex, destination: ostkreuz, departure: at(15), arrival: at(22), line: Line(name: "S5", product: .suburban),
                         direction: "Strausberg Nord")
        second.departurePlatform = "4"
        second.arrivalDelay = 120
        return Journey(legs: [first, second], refreshToken: token)
    }

    @ViewBuilder
    static func view(_ screen: String) -> some View {
        switch screen {
        case "trip": NavigationStack { FollowedTripView() }.onAppear { fill() }
        case "stop":
            NavigationStack {
                StopView(stop: alex, sample: [
                    ("U8", Product.subway, "Wittenau", 1.0), ("S5", .suburban, "Strausberg Nord", 3), ("M48", .bus, "Busseallee", 4),
                    ("RE1", .regional, "Frankfurt (Oder)", 9),
                ].enumerated().map { index, item in
                    Departure(tripId: "\(index)", when: .now.addingTimeInterval(item.3 * 60 + 20), direction: item.2,
                              line: Line(name: item.0, product: item.1))
                })
            }
        case "connections":
            NavigationStack {
                ConnectionsView(from: hermannplatz, to: ostkreuz, title: "Work",
                                sample: [journey(in: 4, token: "a"), journey(in: 9, token: "b")])
            }
        default: WatchHomeView().onAppear { fill() }
        }
    }

    private static func fill() {
        var state = WatchState()
        state.home = hermannplatz
        state.work = ostkreuz
        state.recents = [alex]
        let journey = journey(in: -3, token: "sample")
        WatchStore.shared.showSample(state: state, journey: journey, trip: WatchState.Trip(
            token: "sample", journeyId: journey.id, destination: "S Ostkreuz", arrival: journey.arrival ?? .now,
            hints: [0: "Board at the front", 1: "Board in the middle"], exits: [0: "Alexanderstraße"], phoneAlerts: true))
    }
}
#endif

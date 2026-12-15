import SwiftUI
import TransitKit

/// The next thing in the calendar, with a shortcut to plan the trip there.
struct PlannedCard: View {
    @Environment(PlannerStore.self) private var planner
    @Environment(AppRouter.self) private var router
    @Environment(LocationProvider.self) private var location
    @Environment(SavedPlaces.self) private var saved
    /// Shown inside the commute tile instead of as a tile of its own.
    var embedded = false

    /// The event the card is about: the next one, if it is within a day and a half.
    static func event(in planner: PlannerStore) -> PlannedEvent? {
        guard let event = planner.upcoming.first, event.start.timeIntervalSinceNow < 36 * 3600 else { return nil }
        return event
    }

    var body: some View {
        if let event = Self.event(in: planner) {
            let label = planner.label(event.labelID)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: label.symbol)
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(label.color, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.start <= .now ? "NOW" : "UP NEXT")
                        .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Text(event.title.isEmpty ? label.name : event.title)
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(event.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                         + " to " + event.end.formatted(.dateTime.hour().minute()))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let leave = event.leaveAt, leave < event.start {
                        Label("Leave " + leave.formatted(.dateTime.hour().minute()), systemImage: "figure.walk")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    if let place = event.place {
                        Text(place.name).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if !embedded, let place = event.place, let from = origin {
                    Button { router.plan(from: from, to: place) } label: {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Plan a trip there")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(Tile(embedded: embedded))
        }
    }

    private var origin: Place? {
        location.coordinate.map(Place.currentLocation) ?? saved.home
    }
}

private struct Tile: ViewModifier {
    let embedded: Bool

    func body(content: Content) -> some View {
        if embedded { content } else { content.padding(14).glassPanel() }
    }
}

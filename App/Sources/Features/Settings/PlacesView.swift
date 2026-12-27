import SwiftUI
import TransitKit

/// The one place for Home, Work and the trips between them.
struct PlacesView: View {
    enum Editing: String, Identifiable { case home, work; var id: String { rawValue } }

    @Environment(SavedPlaces.self) private var saved
    @Environment(CommuteStore.self) private var commute
    @State private var editing: Editing?

    var body: some View {
        List {
            Section {
                placeRow("Home", icon: "house.fill", color: .blue, place: saved.home, which: .home) { saved.setHome(nil) }
                placeRow("Work", icon: "briefcase.fill", color: .indigo, place: saved.work, which: .work) { saved.setWork(nil) }
            } header: {
                Text("Places")
            } footer: {
                Text("One tap plans a trip there, from Today, Explore and your watch. Swipe a place to remove it.")
            }

            Section {
                ForEach(commute.plans) { plan in
                    NavigationLink {
                        CommuteEditorView(plan: plan)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plan.name)
                            Text("\(plan.from.name) → \(plan.to.name)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(CommuteText.schedule(plan))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("commutePlan")
                }
                if let home = saved.home, let work = saved.work {
                    if !has(from: home, to: work) {
                        add("Add Home → Work", name: "Work", from: home, to: work, edge: .start, id: "addToWork")
                    }
                    if !has(from: work, to: home) {
                        add("Add Work → Home", name: "Home", from: work, to: home, edge: .end, id: "addToHome")
                    }
                }
                NavigationLink {
                    CommuteEditorView(plan: nil, defaultFrom: saved.home, defaultTo: saved.work)
                } label: {
                    Label("Add another trip", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("addCommute")
            } header: {
                Text("Your commute")
            } footer: {
                Text("Follows the shifts in your calendar: Flink shows when to leave, and tells you about delays, cancellations and disruptions on the way.")
            }
        }
        .navigationTitle("Home, work and commute")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { which in
            PlaceSearchView(title: which == .home ? "Home" : "Work", offerCurrentLocation: false) { place in
                if which == .home { saved.setHome(place) } else { saved.setWork(place) }
            }
        }
    }

    private func has(from: Place, to: Place) -> Bool {
        commute.plans.contains { $0.from.id == from.id && $0.to.id == to.id }
    }

    private func add(_ title: String, name: String, from: Place, to: Place, edge: CommutePlan.CalendarEdge, id: String) -> some View {
        NavigationLink {
            CommuteEditorView(plan: nil, defaultFrom: from, defaultTo: to, defaultName: name, defaultEdge: edge)
        } label: {
            Label(title, systemImage: "plus.circle")
        }
        .accessibilityIdentifier(id)
    }

    private func placeRow(_ title: String, icon: String, color: Color, place: Place?, which: Editing,
                          remove: @escaping () -> Void) -> some View {
        Button { editing = which } label: {
            HStack(spacing: 12) {
                PlaceIcon(systemName: icon, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(.primary)
                    Text(place?.name ?? "Set address")
                        .font(.caption)
                        .foregroundStyle(place == nil ? Color.accentColor : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(place == nil ? "" : "Change").font(.subheadline).foregroundStyle(Color.accentColor)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            if place != nil { Button("Remove", role: .destructive, action: remove) }
        }
        .accessibilityIdentifier("edit\(title)")
    }
}

/// The round icon of Home and Work.
struct PlaceIcon: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: systemName)
            .font(size < 34 ? .footnote : .subheadline)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: Circle())
    }
}

import SwiftUI
import TransitKit

/// A sheet to find a stop, address or point of interest.
struct PlaceSearchView: View {
    let title: String
    var stopsOnly = false
    var offerCurrentLocation = true
    let onSelect: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location
    @Environment(RecentPlaces.self) private var recents

    @State private var query = ""
    @State private var results: [Place] = []
    @State private var error: String?
    @State private var isSearching = false
    @State private var waitingForLocation = false

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if offerCurrentLocation && !stopsOnly {
                        Button {
                            location.request()
                            if let coordinate = location.coordinate {
                                choose(.currentLocation(coordinate))
                            } else {
                                waitingForLocation = true
                            }
                        } label: {
                            Label(location.coordinate == nil ? "Current Location (locating…)" : "Current Location",
                                  systemImage: "location.fill")
                        }
                        .disabled(location.isDenied)
                    }
                    let recentPlaces = stopsOnly ? recents.stops : recents.places
                    if !recentPlaces.isEmpty {
                        Section("Recent") {
                            ForEach(recentPlaces) { place in
                                Button { choose(place) } label: { PlaceRow(place: place) }
                            }
                        }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else if results.isEmpty && !isSearching {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(results) { place in
                        Button { choose(place) } label: { PlaceRow(place: place) }
                            .accessibilityIdentifier("placeResult")
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: stopsOnly ? "Station or stop" : "Stop, address or place")
            .overlay(alignment: .top) {
                if isSearching { ProgressView().padding() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task(id: query) { await search() }
            .onChange(of: location.coordinate) { _, coordinate in
                if waitingForLocation, let coordinate { choose(.currentLocation(coordinate)) }
            }
            .onAppear { if offerCurrentLocation && !stopsOnly { location.request() } }
        }
    }

    private func choose(_ place: Place) {
        recents.add(place)
        onSelect(place)
        dismiss()
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else {
            results = []
            error = nil
            return
        }
        // Debounce: a newer keystroke cancels this task during the sleep.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let found = try await client.searchLocations(text, results: 15, stopsOnly: stopsOnly)
            guard !Task.isCancelled else { return }
            results = found
            error = nil
        } catch is CancellationError {
        } catch let urlError as URLError where urlError.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PlaceRow: View {
    let place: Place

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).foregroundStyle(.primary)
                if place.isStop {
                    ProductIcons(products: place.products)
                }
            }
            Spacer()
            if let distance = place.distance {
                Text("\(distance) m").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var icon: String {
        if place.id == "current-location" { return "location.fill" }
        if place.isStop { return "tram.fill" }
        if place.isPointOfInterest { return "star" }
        return "mappin"
    }
}

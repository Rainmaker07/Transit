import SwiftUI
import TransitKit

/// Change a trip in the history: when it happened, each ride's line, stops and times, add a ride
/// that was missing or take one out that you didn't ride, and add a note.
struct TripEditorView: View {
    let tripId: UUID
    @Environment(TakenTripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var trip: TakenTrip?
    /// Which stop is being searched for: the leg and whether it is the start.
    @State private var searching: StopSearch?

    struct StopSearch: Identifiable {
        var index: Int
        var origin: Bool
        var id: String { "\(index)-\(origin)" }
    }

    var body: some View {
        NavigationStack {
            Group {
                if trip != nil {
                    Form {
                        Section("Day") {
                            DatePicker("Date", selection: dayBinding, displayedComponents: .date)
                        }
                        Section("Route") {
                            ForEach(legIndices, id: \.self) { index in legEditor(index) }
                                .onDelete { trip?.legs.remove(atOffsets: $0) }
                            Button {
                                let last = trip?.legs.last
                                trip?.legs.append(TakenLeg(lineName: "", product: .subway, origin: last?.destination ?? "",
                                                           destination: "", departure: last?.arrival, arrival: nil))
                            } label: {
                                Label("Add a ride", systemImage: "plus")
                            }
                            .accessibilityIdentifier("addRide")
                        }
                        Section("Note") {
                            TextField("Optional", text: noteBinding, axis: .vertical)
                        }
                    }
                } else {
                    ContentUnavailableView("Trip deleted", systemImage: "trash")
                }
            }
            .navigationTitle("Edit trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if var trip {
                            trip.legs.removeAll { $0.isTransit && ($0.lineName ?? "").isEmpty && $0.origin.isEmpty && $0.destination.isEmpty }
                            trip.refreshSummary()
                            store.save(trip)
                        }
                        dismiss()
                    }
                    .disabled(trip?.legs.isEmpty ?? true)
                    .accessibilityIdentifier("saveTrip")
                }
            }
        }
        .sheet(item: $searching) { search in
            PlaceSearchView(title: search.origin ? "From" : "To", stopsOnly: true, offerCurrentLocation: false) { place in
                guard trip?.legs.indices.contains(search.index) == true else { return }
                if search.origin {
                    trip?.legs[search.index].origin = place.name
                    trip?.legs[search.index].originId = StopID.normalize(place.id)
                } else {
                    trip?.legs[search.index].destination = place.name
                    trip?.legs[search.index].destinationId = StopID.normalize(place.id)
                    trip?.legs[search.index].platformId = nil
                    trip?.legs[search.index].exitId = nil
                    trip?.legs[search.index].exitName = nil
                    trip?.legs[search.index].section = nil
                }
                trip?.legs[search.index].rideDistance = nil
            }
        }
        .onAppear { if trip == nil { trip = store.trip(id: tripId) } }
    }

    private var legIndices: [Int] { Array((trip?.legs.indices) ?? 0..<0) }

    @ViewBuilder private func legEditor(_ index: Int) -> some View {
        let leg = trip?.legs[index]
        VStack(alignment: .leading, spacing: 6) {
            if leg?.walking == true {
                Label("Walk", systemImage: "figure.walk").font(.subheadline.weight(.semibold))
            } else {
                HStack {
                    TextField("Line", text: text(index, \.lineName))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .frame(maxWidth: 90)
                    Picker("Type", selection: product(index)) {
                        ForEach(Product.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                }
            }
            HStack {
                TextField("From", text: place(index, origin: true))
                Button { searching = StopSearch(index: index, origin: true) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Search the start stop")
            }
            HStack {
                TextField("To", text: place(index, origin: false))
                Button { searching = StopSearch(index: index, origin: false) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Search the end stop")
            }
            HStack {
                DatePicker("Leaves", selection: time(index, \.departure), displayedComponents: .hourAndMinute)
                DatePicker("Arrives", selection: time(index, \.arrival), displayedComponents: .hourAndMinute)
            }
            .font(.footnote)
        }
        .padding(.vertical, 2)
    }

    // MARK: Bindings

    private var dayBinding: Binding<Date> {
        Binding(
            get: { trip?.departure ?? .now },
            set: { newDay in
                guard var edited = trip else { return }
                let calendar = Calendar.current
                // Move every time of the trip to the chosen day, keeping the clock times.
                func moved(_ date: Date?) -> Date? {
                    guard let date else { return nil }
                    let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
                    var day = calendar.dateComponents([.year, .month, .day], from: newDay)
                    day.hour = clock.hour; day.minute = clock.minute; day.second = clock.second
                    return calendar.date(from: day)
                }
                edited.departure = moved(edited.departure) ?? edited.departure
                edited.arrival = moved(edited.arrival)
                for i in edited.legs.indices {
                    edited.legs[i].departure = moved(edited.legs[i].departure)
                    edited.legs[i].arrival = moved(edited.legs[i].arrival)
                    edited.legs[i].plannedDeparture = moved(edited.legs[i].plannedDeparture)
                    edited.legs[i].plannedArrival = moved(edited.legs[i].plannedArrival)
                }
                trip = edited
            }
        )
    }

    private var noteBinding: Binding<String> {
        Binding(get: { trip?.note ?? "" }, set: { trip?.note = $0.isEmpty ? nil : $0 })
    }

    private func text(_ index: Int, _ keyPath: WritableKeyPath<TakenLeg, String?>) -> Binding<String> {
        Binding(get: { trip?.legs[index][keyPath: keyPath] ?? "" },
                set: { if trip?.legs.indices.contains(index) == true { trip?.legs[index][keyPath: keyPath] = $0 } })
    }

    private func product(_ index: Int) -> Binding<Product> {
        Binding(get: { trip?.legs[index].product ?? .subway },
                set: { if trip?.legs.indices.contains(index) == true { trip?.legs[index].product = $0 } })
    }

    /// Changing a stop drops what was known about the old one (its id, distance and exit).
    private func place(_ index: Int, origin: Bool) -> Binding<String> {
        Binding(
            get: { origin ? trip?.legs[index].origin ?? "" : trip?.legs[index].destination ?? "" },
            set: { value in
                guard trip?.legs.indices.contains(index) == true else { return }
                if origin { trip?.legs[index].origin = value; trip?.legs[index].originId = nil }
                else { trip?.legs[index].destination = value; trip?.legs[index].destinationId = nil }
                trip?.legs[index].rideDistance = nil
                if !origin { trip?.legs[index].platformId = nil; trip?.legs[index].exitId = nil
                    trip?.legs[index].exitName = nil; trip?.legs[index].section = nil }
            }
        )
    }

    private func time(_ index: Int, _ keyPath: WritableKeyPath<TakenLeg, Date?>) -> Binding<Date> {
        Binding(get: { trip?.legs[index][keyPath: keyPath] ?? trip?.departure ?? .now },
                set: { if trip?.legs.indices.contains(index) == true { trip?.legs[index][keyPath: keyPath] = $0 } })
    }
}

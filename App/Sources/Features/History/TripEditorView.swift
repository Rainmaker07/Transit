import SwiftUI
import TransitKit

/// Change a trip in the history: when it happened, each ride's line, stops and times, add a ride
/// that was missing or take one out that you didn't ride, and add a note.
struct TripEditorView: View {
    let tripId: UUID
    @Environment(TakenTripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bvgClient) private var client
    @Environment(WalkingStore.self) private var walking
    @State private var trip: TakenTrip?
    /// Places looked up while recalculating, by name.
    @State private var picked: [String: Place] = [:]
    /// How many changes are being worked out.
    @State private var working = 0
    private var recalculating: Bool { working > 0 }
    /// Which stop is being searched for: the leg and whether it is the start.
    @State private var searching: StopSearch?
    /// The ride whose train is being chosen.
    @State private var choosingTrain: Int?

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
                        Section {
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
                            Button {
                                let last = trip?.legs.last
                                trip?.legs.append(TakenLeg(lineName: nil, product: nil, origin: last?.destination ?? "",
                                                           destination: "", departure: last?.arrival, arrival: nil, walking: true))
                            } label: {
                                Label("Add a walk", systemImage: "figure.walk")
                            }
                            .accessibilityIdentifier("addWalk")
                        } header: {
                            HStack {
                                Text("Route")
                                if recalculating { ProgressView().controlSize(.mini) }
                            }
                        } footer: {
                            Text("Search for another stop and Flink works out the times again: from the timetable for a ride, from the distance at your walking speed for a walk. The legs after it move along.")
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
                            trip.legs.removeAll { ($0.isTransit || $0.walking) && ($0.lineName ?? "").isEmpty && $0.origin.isEmpty && $0.destination.isEmpty }
                            trip.refreshSummary()
                            store.save(trip)
                        }
                        dismiss()
                    }
                    // Saved earlier, the trip would keep the times and the next start of the old stop.
                    .disabled((trip?.legs.isEmpty ?? true) || recalculating)
                    .accessibilityIdentifier("saveTrip")
                }
            }
        }
        .sheet(isPresented: Binding(get: { choosingTrain != nil }, set: { if !$0 { choosingTrain = nil } })) {
            if let index = choosingTrain, let leg = trip?.legs[safe: index] {
                TrainPickerView(leg: leg) { changed in
                    let oldDestination = leg.destination
                    let oldArrival = leg.arrival
                    guard trip?.legs.indices.contains(index) == true else { return }
                    trip?.legs[index] = changed
                    Task { await recalculate(index, oldDestination: oldDestination, oldArrival: oldArrival, recompute: false) }
                }
            }
        }
        .sheet(item: $searching) { search in
            PlaceSearchView(title: search.origin ? "From" : "To", stopsOnly: true, offerCurrentLocation: false) { place in
                guard trip?.legs.indices.contains(search.index) == true else { return }
                let oldDestination = trip?.legs[search.index].destination ?? ""
                let oldArrival = trip?.legs[search.index].arrival
                picked[place.name] = place
                if search.origin {
                    trip?.legs[search.index].origin = place.name
                    trip?.legs[search.index].originId = StopID.normalize(place.id)
                } else {
                    trip?.legs[search.index].destination = place.name
                    trip?.legs[search.index].destinationId = StopID.normalize(place.id)
                }
                trip?.legs[search.index].forgetOldStop(isStart: search.origin)
                let index = search.index
                Task { await recalculate(index, oldDestination: oldDestination, oldArrival: oldArrival, recompute: true) }
            }
        }
        .onAppear { if trip == nil { trip = store.trip(id: tripId) } }
    }

    private var legIndices: [Int] { Array((trip?.legs.indices) ?? 0..<0) }

    @ViewBuilder private func legEditor(_ index: Int) -> some View {
        let leg = trip?.legs[safe: index]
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
                TextField("From", text: place(index, origin: true), axis: .vertical)
                Button { searching = StopSearch(index: index, origin: true) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Search the start stop")
            }
            HStack {
                TextField("To", text: place(index, origin: false), axis: .vertical)
                Button { searching = StopSearch(index: index, origin: false) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Search the end stop")
            }
            HStack {
                DatePicker("Leaves", selection: time(index, \.departure), displayedComponents: .hourAndMinute)
                DatePicker("Arrives", selection: time(index, \.arrival), displayedComponents: .hourAndMinute)
            }
            .font(.footnote)
            if leg?.isTransit == true {
                // What the delay really was, when the timetable's figure is missing or wrong.
                VStack(spacing: 12) {
                    Stepper(value: delayMinutes(index, \.departureDelay), in: -10...180) {
                        Text("Late leaving: \(delayLabel(leg?.departureDelay))").font(.footnote)
                    }
                    Divider()
                    Stepper(value: delayMinutes(index, \.arrivalDelay), in: -10...180) {
                        Text("Late arriving: \(delayLabel(leg?.arrivalDelay))").font(.footnote)
                    }
                    .accessibilityIdentifier("arrivalDelayStepper")
                }
                .padding(.vertical, 6)
                if leg?.originId != nil, leg?.destinationId != nil {
                    Button { choosingTrain = index } label: {
                        Label("Another train of this line", systemImage: "tram.fill").font(.footnote)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("anotherTrain")
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func delayLabel(_ seconds: Int?) -> String {
        guard let seconds else { return "not recorded" }
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes == 0 ? "on time" : minutes > 0 ? "+\(minutes) min" : "\(minutes) min"
    }

    /// A delay in whole minutes; an unrecorded one starts at 0.
    private func delayMinutes(_ index: Int, _ keyPath: WritableKeyPath<TakenLeg, Int?>) -> Binding<Int> {
        Binding(
            get: { (trip?.legs[safe: index]?[keyPath: keyPath] ?? 0) / 60 },
            set: {
                guard trip?.legs.indices.contains(index) == true else { return }
                trip?.legs[index][keyPath: keyPath] = $0 * 60
            }
        )
    }

    // MARK: Recalculating

    /// The place for a stop or address of the trip, from the search or the timetable service.
    private func resolve(name: String, id: String?) async -> Place? {
        if let place = picked[name] { return place }
        if let id, !id.isEmpty, let place = try? await client.stop(id: id) {
            picked[name] = place
            return place
        }
        if !name.isEmpty, let place = try? await client.searchLocations(name, results: 1).first {
            picked[name] = place
            return place
        }
        return nil
    }

    /// The timetable's departure and arrival of a line between two stops, nearest to `around`.
    private func timetableRide(line: String, from: Place, to: Place, around: Date) async -> (Date, Date)? {
        guard let response = try? await client.journeys(from: from, to: to, time: .departure(around), results: 4) else { return nil }
        let want = line.uppercased().replacingOccurrences(of: " ", with: "")
        var best: (Date, Date)?
        for journey in response.journeys {
            for leg in journey.legs where leg.line?.name.uppercased().replacingOccurrences(of: " ", with: "") == want {
                guard let departs = leg.plannedDeparture ?? leg.departure, let arrives = leg.plannedArrival ?? leg.arrival else { continue }
                if best == nil || abs(departs.timeIntervalSince(around)) < abs(best!.0.timeIntervalSince(around)) {
                    best = (departs, arrives)
                }
            }
        }
        guard let best, abs(best.0.timeIntervalSince(around)) < 45 * 60 else { return nil }
        return best
    }

    /// Works out the times of a leg again after its stops changed, then moves the legs after it:
    /// a following leg that started where this one ended starts there now, and keeps its own length.
    private func recalculate(_ index: Int, oldDestination: String, oldArrival: Date?, recompute: Bool) async {
        guard let existing = trip?.legs[safe: index] else { return }
        var leg = existing
        working += 1
        defer { working -= 1 }
        if recompute, let start = leg.departure,
           let from = await resolve(name: leg.origin, id: leg.originId),
           let to = await resolve(name: leg.destination, id: leg.destinationId) {
            if leg.originId == nil, from.isStop { leg.originId = StopID.normalize(from.id) }
            if leg.destinationId == nil, to.isStop { leg.destinationId = StopID.normalize(to.id) }
            let metres = (from.coordinate.flatMap { a in to.coordinate.map { a.distance(to: $0) } } ?? 0) * 1.25
            if leg.walking {
                if metres > 0 {
                    leg.distance = Int(metres)
                    leg.arrival = start.addingTimeInterval(walking.speed.duration(forMeters: metres))
                }
            } else if let found = await timetableRide(line: leg.lineName ?? "", from: from, to: to, around: start) {
                leg.departure = found.0
                leg.arrival = found.1
                leg.plannedDeparture = found.0
                leg.plannedArrival = found.1
                leg.departureDelay = nil
                leg.arrivalDelay = nil
            } else if metres > 0 {
                // Without a timetable answer (a day long ago, no such line): the distance at a typical speed.
                let seconds = metres / 1000 / CarbonSavings.typicalSpeed(leg.product) * 3600 + 60
                leg.arrival = start.addingTimeInterval(seconds)
            }
            if metres > 0 { leg.rideDistance = leg.walking ? nil : Int(metres) }
            picked[leg.origin] = from
            picked[leg.destination] = to
        }
        // Deleted or changed again while the timetable was asked: then this answer is for the ride as it was.
        guard trip?.legs[safe: index] == existing else { return }
        trip?.legs[index] = leg

        let next = index + 1
        guard let oldArrival, let newArrival = leg.arrival, var follower = trip?.legs[safe: next] else { return }
        // The trip now ends elsewhere: a last walk from the old stop to another stop (the one first planned
        // for) was never taken. A walk on to an address stays, and starts from the new stop.
        if follower.walking, trip?.legs.count == next + 1, follower.origin == oldDestination, leg.destination != oldDestination,
           follower.destinationId != nil {
            trip?.legs.remove(at: next)
            return
        }
        let before = follower
        var stopsChanged = false
        if follower.origin == oldDestination, leg.destination != oldDestination {
            follower.origin = leg.destination
            follower.originId = leg.destinationId
            follower.forgetOldStop(isStart: true)
            stopsChanged = true
        }
        if let departs = follower.departure, abs(departs.timeIntervalSince(oldArrival)) < 120 {
            let shift = newArrival.timeIntervalSince(departs)
            follower.departure = newArrival
            follower.arrival = follower.arrival?.addingTimeInterval(shift)
        }
        guard follower != before else { return }
        trip?.legs[next] = follower
        await recalculate(next, oldDestination: follower.destination, oldArrival: before.arrival, recompute: stopsChanged)
    }

    // MARK: Bindings

    private var dayBinding: Binding<Date> {
        Binding(
            get: { trip?.departure ?? .now },
            set: { newDay in
                guard var edited = trip else { return }
                let calendar = Calendar.current
                // Move every time of the trip by the same number of days, keeping the clock times: a
                // trip across midnight still ends the day after it began.
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: edited.departure),
                                                   to: calendar.startOfDay(for: newDay)).day ?? 0
                func moved(_ date: Date?) -> Date? {
                    date.flatMap { calendar.date(byAdding: .day, value: days, to: $0) }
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
        Binding(get: { trip?.legs[safe: index]?[keyPath: keyPath] ?? "" },
                set: {
                    guard trip?.legs.indices.contains(index) == true else { return }
                    trip?.legs[index][keyPath: keyPath] = $0
                    if keyPath == \TakenLeg.lineName { forgetTheOldLine(index) }
                })
    }

    private func product(_ index: Int) -> Binding<Product> {
        Binding(get: { trip?.legs[safe: index]?.product ?? .subway },
                set: {
                    guard trip?.legs.indices.contains(index) == true else { return }
                    trip?.legs[index].product = $0
                    forgetTheOldLine(index)
                })
    }

    /// A ride changed to another line no longer has the stops, route or train of the old one.
    /// The stops in between are worked out again from the network.
    private func forgetTheOldLine(_ index: Int) {
        trip?.legs[index].passed = nil
        trip?.legs[index].route = nil
        trip?.legs[index].tripId = nil
    }

    /// Changing a stop drops what was known about the old one (its id, distance and exit).
    private func place(_ index: Int, origin: Bool) -> Binding<String> {
        Binding(
            get: { (origin ? trip?.legs[safe: index]?.origin : trip?.legs[safe: index]?.destination) ?? "" },
            set: { value in
                // A text field also hands back the same text, when it is only tapped.
                guard let leg = trip?.legs[safe: index], (origin ? leg.origin : leg.destination) != value else { return }
                if origin { trip?.legs[index].origin = value; trip?.legs[index].originId = nil }
                else { trip?.legs[index].destination = value; trip?.legs[index].destinationId = nil }
                trip?.legs[index].forgetOldStop(isStart: origin)
            }
        )
    }

    private func time(_ index: Int, _ keyPath: WritableKeyPath<TakenLeg, Date?>) -> Binding<Date> {
        Binding(get: { trip?.legs[safe: index]?[keyPath: keyPath] ?? trip?.departure ?? .now },
                set: { if trip?.legs.indices.contains(index) == true { trip?.legs[index][keyPath: keyPath] = $0 } })
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

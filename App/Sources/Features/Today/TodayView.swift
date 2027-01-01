import SwiftUI
import TransitKit

/// Today at a glance: the next trip you are likely to take, Home and Work, and trips you take often.
struct TodayView: View {
    @Environment(TripHistory.self) private var history
    @Environment(SavedPlaces.self) private var saved
    @Environment(LocationProvider.self) private var location
    @Environment(AppRouter.self) private var router
    @Environment(RecentPlaces.self) private var recents
    @Environment(TakenTripStore.self) private var takenTrips

    @Environment(\.scenePhase) private var scenePhase
    @State private var editing: PlacesView.Editing?
    @State private var showingPlaces = false
    /// Bumped on pull to refresh and when the app comes back, so the cards load again.
    @State private var pulls = 0
    @State private var refreshTick = 0
    @State private var showingHistory = false
    @State private var showingCalendar = false
    @Environment(PlannerStore.self) private var planner
    @Environment(CommuteStore.self) private var commute

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    ReinstallBanner()
                    // With a commute tile the event is shown inside it.
                    if commute.next == nil { PlannedCard() }
                    UsualLineDisruptions()
                    RainCard()
                    WinterCard()
                    AnotherWayCard()
                    LiveTripCard()
                    CommuteCard()
                    UsualTripCard(refreshTick: refreshTick)
                    if let home = saved.home, let here = currentPlace, !isHere(home), LastTrain.isEvening(.now) {
                        LastTrainCard(from: here, home: home, refreshTick: refreshTick)
                    }
                    if let target = nextTarget {
                        NextTripCard(from: target.from, to: target.to, title: target.title, refreshTick: refreshTick)
                        placesRow
                    } else if saved.home == nil && saved.work == nil {
                        // Nothing set up yet: what leaves around you makes the page useful from the start.
                        placesRow
                        NearbyDepartures(skipping: stopsToShow, refreshTick: refreshTick)
                        setupCard
                    } else {
                        setupCard
                        placesRow
                    }
                    frequentSection
                    ForEach(stopsToShow) { stop in
                        FavouriteStopCard(stop: stop)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(GlassBackdrop())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editing) { which in
                PlaceSearchView(title: which == .home ? "Home" : "Work", offerCurrentLocation: false) { place in
                    if which == .home { saved.setHome(place) } else { saved.setWork(place) }
                }
            }
            .sheet(isPresented: $showingPlaces) {
                NavigationStack {
                    PlacesView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingPlaces = false } } }
                }
            }
            .sheet(isPresented: $showingHistory) { HistoryView() }
            .sheet(isPresented: $showingCalendar) { CalendarView() }
            .sensoryFeedback(.impact(weight: .medium), trigger: pulls)
            .refreshable {
                pulls += 1
                location.request()
                refreshTick += 1
            }
            .onAppear { location.request() }
            // Home already: no reminder of the last train there.
            .task(id: isHome) { if isHome { LastTrainCard.cancelReminder() } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    location.request()
                    refreshTick += 1
                }
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(greeting)
                    .font(.largeTitle.weight(.heavy))
            }
            Spacer()
            HStack(spacing: 8) {
            Button { showingCalendar = true } label: {
                Image(systemName: "calendar")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
            }
            .glassCapsule()
            .accessibilityLabel("Calendar")
            .accessibilityIdentifier("calendarButton")
            Button { showingHistory = true } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
            }
            .glassCapsule()
            .accessibilityLabel("Your trips")
            .accessibilityIdentifier("historyButton")
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 4)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var currentPlace: Place? {
        location.coordinate.map(Place.currentLocation)
    }

    /// A trip you took from here at this time of day on several days, else the commute that fits the
    /// time of day. A trip only searched for is never put here.
    private var nextTarget: (from: Place, to: Place, title: String)? {
        // First what you took before from here, at about this hour, on a like day.
        if let from = currentPlace ?? saved.home,
           let suggestion = takenTrips.suggestion(here: location.coordinate) {
            return (from, suggestion.destination, "To \(suggestion.destination.name)")
        }
        let morning = Calendar.current.component(.hour, from: .now) < 12
        let candidates = (morning ? [saved.work, saved.home] : [saved.home, saved.work]).compactMap { $0 }
        // Never a trip to where you already are: at work "To Work" is skipped, at home "To Home".
        guard let destination = candidates.first(where: { !isHere($0) }) else { return nil }
        let origin = currentPlace ?? (destination == saved.home ? saved.work : saved.home)
        guard let origin, origin.id != destination.id else { return nil }
        return (origin, destination, destination == saved.home ? "To Home" : "To Work")
    }

    /// Your favourite stops close by, nearest first; without one, the stop you looked at last near here.
    private var stopsToShow: [Place] {
        guard let here = location.coordinate else {
            return saved.favourites.isEmpty ? recents.stops.first.map { [$0] } ?? [] : Array(saved.favourites.prefix(2))
        }
        let near = saved.favourites
            .compactMap { stop in stop.coordinate.map { (stop: stop, distance: here.distance(to: $0)) } }
            .filter { $0.distance < 1500 }
            .sorted { $0.distance < $1.distance }
        return near.isEmpty ? nearbyRecentStop.map { [$0] } ?? [] : near.prefix(2).map(\.stop)
    }

    /// The stop you looked at most recently that is close by. One across town isn't useful on Today.
    private var nearbyRecentStop: Place? {
        guard let here = location.coordinate else { return recents.stops.first }
        return recents.stops.first { stop in
            guard let coordinate = stop.coordinate else { return false }
            return here.distance(to: coordinate) < 1500
        }
    }

    /// Whether you are at this place now: within 250 m, or at the same stop.
    private func isHere(_ place: Place) -> Bool {
        guard let here = location.coordinate, let coordinate = place.coordinate else { return false }
        return here.distance(to: coordinate) < 250
    }

    private var isHome: Bool { saved.home.map(isHere) ?? false }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your next trip shows up here").font(.headline)
            Text("Set Home and Work, or tick trips as taken: one taken on three days, from the same place at about the same time, appears on its own.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Set Home, Work and commute") { showingPlaces = true }
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("setUpPlaces")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassPanel(cornerRadius: 28)
    }

    private var placesRow: some View {
        HStack(spacing: 10) {
            placeButton(title: "Home", place: saved.home, icon: "house.fill", color: .blue) { editing = .home }
            placeButton(title: "Work", place: saved.work, icon: "briefcase.fill", color: .indigo) { editing = .work }
        }
    }

    private func placeButton(title: String, place: Place?, icon: String, color: Color, edit: @escaping () -> Void) -> some View {
        Button {
            if let place, let origin = currentPlace ?? (place == saved.home ? saved.work : saved.home) {
                router.plan(from: origin, to: place)
            } else {
                edit()
            }
        } label: {
            HStack(spacing: 10) {
                PlaceIcon(systemName: icon, color: color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
                    Text(place?.name ?? "Set address")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .glassPanel(cornerRadius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Change \(title)", systemImage: "pencil", action: edit)
            Button("Home, work and commute", systemImage: "slider.horizontal.3") { showingPlaces = true }
        }
        .accessibilityIdentifier("place\(title)")
    }

    @ViewBuilder private var frequentSection: some View {
        let trips = Array(history.frequent.prefix(4))
        if !trips.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Frequent trips").font(.headline.weight(.heavy))
                    Spacer()
                    Text("learned from your searches").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.bottom, 6)
                ForEach(Array(trips.enumerated()), id: \.element.id) { index, trip in
                    Button { router.plan(from: trip.from, to: trip.to) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                                .font(.title2)
                                .foregroundStyle(Color.white, [Color.green, .purple, .orange, .pink][index % 4])
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(trip.from.name) → \(trip.to.name)")
                                    .font(.subheadline.bold())
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(trip.pattern).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < trips.count - 1 { Divider() }
                }
            }
            .padding(14)
            .glassPanel(cornerRadius: 28)
        }
    }
}

/// The next departures at the two stops closest by.
struct NearbyDepartures: View {
    /// Stops the page shows anyway.
    var skipping: [Place] = []
    var refreshTick = 0

    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location
    @State private var stops: [Place] = []

    var body: some View {
        let shown = stops.filter { stop in !skipping.contains { StopID.same($0.id, stop.id) } }.prefix(2)
        VStack(alignment: .leading, spacing: 10) {
            if !shown.isEmpty {
                Text("LEAVING NEAR YOU")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                ForEach(Array(shown)) { stop in
                    FavouriteStopCard(stop: stop)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nearbyDepartures")
        // Again after about 100 metres.
        .task(id: "\(location.coordinate.map { String(format: "%.3f,%.3f", $0.latitude, $0.longitude) } ?? "")#\(refreshTick)") {
            guard let here = location.coordinate,
                  let found = try? await client.nearbyStops(near: here, results: 4, maxDistance: 1000), !Task.isCancelled else { return }
            stops = found
        }
    }
}

/// Countdown to the next departure of a trip, with where to board.
struct NextTripCard: View {
    let from: Place
    let to: Place
    let title: String
    var refreshTick = 0

    @Environment(\.bvgClient) private var client
    @Environment(ExitStore.self) private var exitStore
    @Environment(AppRouter.self) private var router

    @AppStorage("vbbOnly") private var vbbOnly = true
    @State private var journey: Journey?
    @State private var failed = false
    /// Every connection in the next while is cancelled: no countdown to a train that doesn't run.
    @State private var allCancelled = false
    /// The trip `journey` belongs to.
    @State private var loadedTrip: String?

    private var firstRide: (index: Int, leg: Leg)? {
        guard let journey, let index = journey.legs.firstIndex(where: \.isTransit) else { return nil }
        return (index, journey.legs[index])
    }

    var body: some View {
        Button { router.plan(from: from, to: to) } label: {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("NEXT · \(title)").font(.subheadline.weight(.bold)).opacity(0.9).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if let line = firstRide?.leg.line {
                            Text(line.name)
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(LineColors.background(for: line))
                                .padding(.horizontal, 7).padding(.vertical, 1)
                                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    if let ride = firstRide {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(minutes(until: ride.leg.departure ?? ride.leg.plannedDeparture, now: context.date))
                                .font(.system(size: 58, weight: .heavy))
                                .monospacedDigit()
                            Text("min").font(.title3.bold())
                            Spacer()
                            Text("\(ride.leg.origin.name)\(ride.leg.departurePlatform.map { " · Pl. \($0)" } ?? "")")
                                .font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.trailing)
                                .opacity(0.9)
                        }
                        Text(subtitle(for: ride.index)).font(.subheadline)
                    } else if let journey {
                        Text(Format.duration(journey.duration)).font(.system(size: 40, weight: .heavy))
                        Text("Walking is quickest from here.").font(.subheadline)
                    } else if allCancelled {
                        Text("The next connections are cancelled").font(.title3.bold())
                        Text("Tap to look for another way.").font(.subheadline)
                    } else if failed {
                        Text("Couldn't load the next connection.").font(.subheadline)
                    } else {
                        ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
                .foregroundStyle(.white)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(cornerRadius: 30, tint: LineColors.background(for: firstRide?.leg.line ?? Line(name: "", product: .subway)).opacity(0.9))
                .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .task(id: reloadKey) {
            // Load, then again once the shown connection has left, while the card is on screen.
            while !Task.isCancelled {
                await load()
                let leaves = firstRide?.leg.departure ?? firstRide?.leg.plannedDeparture
                let wait = leaves.map { $0.timeIntervalSinceNow + 30 } ?? 120
                try? await Task.sleep(for: .seconds(min(max(wait, 30), 300)))
            }
        }
    }

    /// Changes when the start moves by about 100 m, so a new position loads a new connection.
    private var reloadKey: String {
        let position = from.coordinate.map { String(format: "%.3f,%.3f", $0.latitude, $0.longitude) } ?? ""
        return "\(from.id)@\(position)->\(to.id)#\(refreshTick)#\(vbbOnly)"
    }

    private func minutes(until date: Date?, now: Date) -> String {
        guard let date else { return "–" }
        return String(max(0, Int(date.timeIntervalSince(now) / 60)))
    }

    private func subtitle(for index: Int) -> String {
        guard let journey else { return "" }
        var parts: [String] = []
        if let advice = BoardingAdvisor.advice(forLegAt: index, of: journey.legs, database: exitStore.database),
           let option = advice.recommended {
            parts.append(option.section.instruction)
        }
        parts.append("arrive \(Format.time(journey.arrival))")
        return parts.joined(separator: " · ")
    }

    private func load() async {
        let trip = "\(from.id)->\(to.id)"
        if loadedTrip != trip {
            // Not the old trip's times under the new trip's name.
            loadedTrip = trip
            journey = nil
            failed = false
            allCancelled = false
        }
        do {
            let found = try await client.journeys(from: from, to: to, results: 4, settings: .saved).journeys
                .filter { ($0.departure ?? .distantPast) > .now.addingTimeInterval(-60) }
            guard !Task.isCancelled else { return }
            journey = found.firstThatRuns
            allCancelled = journey == nil && !found.isEmpty
            failed = journey == nil && !allCancelled
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            // A connection that has left is no longer the next one.
            if let leaves = firstRide?.leg.departure ?? journey?.departure, leaves < .now { journey = nil }
        }
    }
}

/// The next departures at the most recently viewed stop that is near the user.
struct FavouriteStopCard: View {
    let stop: Place
    @Environment(\.bvgClient) private var client
    @Environment(AppRouter.self) private var router
    @State private var departures: [Departure] = []

    /// The next three that run, and the first cancelled one before them, so cancellations don't fill the card.
    private static func rows(_ coming: [Departure]) -> [Departure] {
        var running = 0, cancelled = 0
        return coming.filter { departure in
            guard running < 3 else { return false }
            if departure.cancelled {
                cancelled += 1
                return cancelled == 1
            }
            running += 1
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    Text(stop.name.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(.secondary)
                    WalkPill(to: stop).offset(y: -3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(stop.name.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(.secondary)
                    WalkPill(to: stop)
                }
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let coming = departures.filter { ($0.bestTime ?? .distantPast) > context.date.addingTimeInterval(-30) }
                VStack(alignment: .leading, spacing: 8) {
                    if coming.isEmpty {
                        Text("No departures loaded").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Self.rows(coming)) { departure in
                        HStack(spacing: 8) {
                            LineBadge(line: departure.line, compact: true)
                            Text(departure.direction ?? "").font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if departure.cancelled {
                                Text("Cancelled").font(.subheadline.bold()).foregroundStyle(.red)
                            } else {
                                Text(Format.relative(departure.bestTime, now: context.date)).font(.subheadline.bold()).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(cornerRadius: 24)
        .onTapGesture { router.openBoard(stop, kind: nil) }
        .task(id: stop.id) {
            // Not the departures of the stop shown before.
            departures = []
            while !Task.isCancelled {
                let cached = DepartureCache.departures(for: stop.id)
                if let cached { departures = cached.items }
                if cached == nil || cached!.age >= DepartureCache.freshFor,
                   // The same look-up as the board's: it starts from what is stored here.
                   let fresh = try? await client.departures(stopId: stop.id, duration: 60, remarks: true), !Task.isCancelled {
                    departures = fresh.sorted { ($0.bestTime ?? .distantFuture) < ($1.bestTime ?? .distantFuture) }
                    DepartureCache.store(departures, for: stop.id)
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

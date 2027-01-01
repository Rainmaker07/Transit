import SwiftUI
import TransitKit

struct TripPlannerView: View {
    enum Field: Hashable, Identifiable {
        /// `stop` is one on the way, by its id; `newStop` adds one.
        case from, to, newStop, stop(UUID)
        var id: Self { self }

        var title: String {
            switch self {
            case .from: return "From"
            case .to: return "To"
            case .newStop, .stop: return "Stop on the way"
            }
        }
    }

    enum TimeMode: String, CaseIterable, Identifiable {
        case now = "Now", departAt = "Depart", arriveBy = "Arrive"
        var id: String { rawValue }
    }

    @Environment(\.bvgClient) private var client
    @Environment(TripHistory.self) private var history
    @Environment(AppRouter.self) private var router
    @Environment(ExitStore.self) private var exitStore
    @Environment(LocationProvider.self) private var location
    /// The start is filled with the current position once, when the screen first has one.
    @State private var startDefaulted = false
    @State private var results = RouteSearch()

    @State private var from: Place?
    @State private var to: Place?
    /// Places to get out at on the way, in order.
    @State private var stops: [TripStop] = []
    @State private var editing: Field?
    @State private var timeMode: TimeMode = .now
    @State private var date = Date()
    /// Leave out ICE/IC/EC so every connection is valid with a VBB ticket.
    @AppStorage("vbbOnly") private var vbbOnly = true
    @AppStorage(RouteOptions.key) private var preferencesData = Data()
    @State private var showingOptions = false

    /// When the options of one search (via, modes, change limit, bike) were last changed, in seconds since 1970.
    @AppStorage("routeFiltersSetAt") private var filtersSetAt: Double = 0
    @Environment(\.scenePhase) private var scenePhase

    private var preferences: Binding<ConnectionPreferences> {
        Binding(get: { RouteOptions.load(preferencesData) }, set: { new in
            if !new.sameSearchFilters(as: RouteOptions.load(preferencesData)) { filtersSetAt = Date.now.timeIntervalSince1970 }
            preferencesData = RouteOptions.save(new)
        })
    }

    /// Via, modes, the change limit and bike are for one search: they clear themselves after an hour.
    private func expireFilters() {
        let current = RouteOptions.load(preferencesData)
        let kept = current.expiringSearchFilters(setAt: filtersSetAt > 0 ? Date(timeIntervalSince1970: filtersSetAt) : nil)
        if !kept.sameSearchFilters(as: current) { preferencesData = RouteOptions.save(kept) }
    }

    @Environment(TakenTripStore.self) private var takenTrips
    @Environment(WeatherStore.self) private var weather
    @State private var showingWhy = false
    @State private var path: [Journey] = []
    /// Set while a connection is open: coming back from it keeps the list as it was.
    @State private var wasViewing = false
    @State private var hints = BoardingHints()
    /// When the search had to use a position from a while ago: when it was measured.
    @State private var oldPosition: Date?

    /// Where to board per connection, kept between redraws.
    private final class BoardingHints {
        var known: [String: String?] = [:]
        /// The exit data they were made from.
        var revision = -1
    }

    // In small pieces: as one expression this screen is more than the compiler can type-check.
    var body: some View {
        NavigationStack(path: $path) {
            followingSearch
                .onChange(of: router.pendingTrip) { _, _ in takePendingTrip() }
                .onChange(of: scenePhase) { _, phase in cameBack(phase) }
                .onChange(of: path) { _, new in opened(new) }
                .onAppear { appeared() }
                .onChange(of: location.coordinate) { _, _ in defaultStart() }
        }
    }

    /// The screen, searching again or clearing when what was asked changes.
    private var followingSearch: some View {
        screen
            .onChange(of: from) { _, _ in clearResults() }
            .onChange(of: to) { _, _ in clearResults() }
            .onChange(of: stops) { old, new in changedStops(old, new) }
            .onChange(of: vbbOnly) { _, _ in optionsChanged() }
            .onChange(of: preferencesData) { _, _ in optionsChanged() }
            // The connections shown are for the time they were searched with: search again.
            .onChange(of: when) { _, _ in optionsChanged(after: 0.8) }
            .sheet(isPresented: $showingOptions) { RouteOptionsView(preferences: preferences) }
    }

    private func changedStops(_ old: [TripStop], _ new: [TripStop]) {
        // Another stay is another way of asking for the same trip; another place is another trip.
        if old.map(\.place) == new.map(\.place) { optionsChanged() } else { clearResults() }
    }

    private func cameBack(_ phase: ScenePhase) {
        guard phase == .active else { return }
        expireFilters()
        if from?.isCurrentLocation == true { location.request() }
        refreshIfOld()
    }

    private func opened(_ path: [Journey]) {
        if !path.isEmpty { wasViewing = true }
    }

    private func appeared() {
        if wasViewing, path.isEmpty { wasViewing = false } else { refreshIfOld() }
        expireFilters()
        takePendingTrip()
        if (from == nil && !startDefaulted) || from?.isCurrentLocation == true { location.request() }
        defaultStart()
    }

    private var screen: some View {
        ScrollView {
            VStack(spacing: 12) {
                searchPanel
                optionsRow
                if timeMode != .now {
                    DatePicker("Time", selection: $date)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .glassPanel(cornerRadius: 20)
                }
                searchButton
                if let error = results.error {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .glassPanel(cornerRadius: 20)
                }
                if let oldPosition, from?.isCurrentLocation == true || to?.isCurrentLocation == true {
                    Label("Your position couldn't be updated. Searched from where you were at \(Format.time(oldPosition)).",
                          systemImage: "location.slash")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .accessibilityIdentifier("oldPosition")
                }
                resultList
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
            // Never wider than the screen, whatever a result contains.
            .containerRelativeFrame(.horizontal)
        }
        .background(GlassBackdrop())
        .navigationTitle("Routes")
        .navigationDestination(for: Journey.self) { JourneyDetailView(journey: $0) }
        .sheet(item: $editing) { field in
            PlaceSearchView(title: field.title, offerCurrentLocation: field == .from || field == .to) { place in
                switch field {
                case .from: from = place; startDefaulted = true
                case .to: to = place
                case .newStop: stops.append(TripStop(place: place))
                case let .stop(id): if let index = stops.firstIndex(where: { $0.id == id }) { stops[index].place = place }
                }
            }
        }
    }

    // MARK: Pieces

    private var searchPanel: some View {
        VStack(spacing: 0) {
            endpointRow(place: from, placeholder: "From", field: .from) {
                Circle().strokeBorder(Color.blue, lineWidth: 3).frame(width: 12, height: 12)
            }
            .accessibilityIdentifier("fromField")
            Divider().padding(.leading, 40)
            ForEach($stops) { $stop in
                stopRow($stop)
                Divider().padding(.leading, 40)
            }
            HStack {
                endpointRow(place: to, placeholder: "To", field: .to) {
                    Image(systemName: "mappin").foregroundStyle(.red)
                }
                .accessibilityIdentifier("toField")
                Button {
                    let previousFrom = from
                    from = to
                    to = previousFrom
                    stops.reverse()
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassCapsule()
                .accessibilityLabel("Swap")
                .disabled(from == nil && to == nil)
            }
            if stops.count < TripStop.most {
                Divider().padding(.leading, 40)
                Button { editing = .newStop } label: {
                    Label(stops.isEmpty ? "Add a stop on the way" : "Add another stop", systemImage: "plus.circle")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
                .accessibilityIdentifier("addStop")
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
        .glassPanel(cornerRadius: 26)
    }

    /// A stop on the way: tap it to change it, how long to stay beside it, and a cross to leave it out.
    private func stopRow(_ stop: Binding<TripStop>) -> some View {
        let value = stop.wrappedValue
        return HStack(spacing: 6) {
            endpointRow(place: value.place, placeholder: "Stop", field: .stop(value.id)) {
                Circle().fill(Color.orange).frame(width: 10, height: 10)
            }
            .accessibilityIdentifier("stopField")
            Menu {
                Picker("Stay for", selection: stop.minutes) {
                    ForEach(TripStop.choices, id: \.self) { Text(Self.stay($0)).tag($0) }
                }
            } label: {
                Text(Self.stay(value.minutes))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(Color.orange.opacity(0.15), in: Capsule())
            }
            .accessibilityLabel("Stay at \(value.place.name): \(Self.stay(value.minutes))")
            .accessibilityIdentifier("stopStay")
            Button { stops.removeAll { $0.id == value.id } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(value.place.name)")
        }
    }

    private static func stay(_ minutes: Int) -> String {
        minutes == 0 ? "No stay" : minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func endpointRow<Icon: View>(place: Place?, placeholder: String, field: Field, @ViewBuilder icon: () -> Icon) -> some View {
        Button {
            editing = field
        } label: {
            HStack(spacing: 12) {
                icon().frame(width: 14)
                Text(place?.name ?? placeholder)
                    .foregroundStyle(place == nil ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            // Grows with a long name instead of cutting it off.
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var optionsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TimeMode.allCases) { mode in
                    Button {
                        // From "Now" the time picker starts at the present, not at when the screen was first opened.
                        if timeMode == .now, date < .now { date = .now }
                        timeMode = mode
                    } label: {
                        Text(mode.rawValue)
                            .padding(.horizontal, 14).frame(height: 36)
                            .contentShape(Capsule())
                    }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(timeMode == mode ? Color.white : Color.primary)
                        .glassCapsule(tint: timeMode == mode ? Color.blue : nil)
                        .buttonStyle(.plain)
                }
                Button {
                    showingOptions = true
                } label: {
                    let count = RouteOptions.activeCount(preferences.wrappedValue)
                    Label(count > 0 ? "Options · \(count)" : "Options", systemImage: "slider.horizontal.3")
                        .padding(.horizontal, 14).frame(height: 36)
                        .contentShape(Capsule())
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RouteOptions.activeCount(preferences.wrappedValue) > 0 ? Color.white : Color.primary)
                .glassCapsule(tint: RouteOptions.activeCount(preferences.wrappedValue) > 0 ? Color.blue : nil)
                .buttonStyle(.plain)
                .accessibilityIdentifier("routeOptionsButton")
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
    }

    private var searchButton: some View {
        Button {
            search()
        } label: {
            HStack {
                Spacer()
                if results.isLoading { ProgressView().tint(.white) } else { Text("Search").bold() }
                Spacer()
            }
            .frame(height: 48)
            .foregroundStyle(.white)
            // The empty parts of a plain button don't take taps unless the shape says so.
            .contentShape(Capsule())
            .glassCapsule(tint: .blue)
        }
        .buttonStyle(.plain)
        .disabled(from == nil || to == nil || results.isLoading)
        .opacity(from == nil || to == nil ? 0.5 : 1)
        .accessibilityIdentifier("searchButton")
    }

    @ViewBuilder private var resultList: some View {
        let journeys = results.journeys
        if !journeys.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let savedAt = results.savedAt {
                    Label {
                        Text("Saved ") + Text(savedAt, style: .relative) + Text(results.isLoading ? " ago · updating" : " ago · couldn't update")
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let fastest = journeys.compactMap(\.duration).min() {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(journeys.count) routes · fastest \(Format.duration(fastest))")
                            .font(.title3.weight(.heavy))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button { showingWhy = true } label: {
                            Label("Why this order", systemImage: "info.circle")
                                .labelStyle(.iconOnly)
                                .font(.title3)
                        }
                        .accessibilityLabel("Why this order")
                        .accessibilityIdentifier("whyOrder")
                    }
                    .padding(.horizontal, 6)
                }
                if results.earlierRef != nil {
                    Button("Earlier") { results.page(earlier: true) }
                        .frame(maxWidth: .infinity)
                }
                let lastTrain = LastTrain.find(in: journeys)
                if let lastTrain {
                    Label(lastTrain.last.flatMap(\.departure).map { "Last train at \(Format.time($0)) – after that only night buses" }
                          ?? "The last train has gone – night buses only",
                          systemImage: "moon.stars.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel(cornerRadius: 18, tint: Color.indigo.opacity(0.15))
                        .accessibilityIdentifier("lastTrainBanner")
                }
                let learned = learnedPreferences()
                ForEach(withNearMisses(ordered(learned: learned))) { journey in
                    NavigationLink(value: journey) {
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                        JourneyRow(journey: journey, boardingHint: boardingHint(for: journey),
                                   tag: lastTrain?.last == journey ? "Last train" : (LastTrain.needsNightLine(journey) ? "Night line" : nil),
                                   habitTag: learned[journey.id]?.tag,
                                   rainTag: rainTag(for: journey),
                                   iceTag: iceTag(for: journey),
                                   riskNote: journey.transferRisk?.message,
                                   stepFreeNote: preferences.wrappedValue.stepFree
                                       ? StepFreeNote.text(journey, database: exitStore.database) : nil,
                                   departed: Self.hasLeft(journey, at: context.date))
                            .opacity(Self.hasLeft(journey, at: context.date) ? 0.6 : 1)
                        }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassPanel(cornerRadius: 22)
                            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("journeyRow")
                }
                if results.laterRef != nil {
                    Button("Later") { results.page(earlier: false) }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .sheet(isPresented: $showingWhy) {
                let learned = learnedPreferences()
                RankingExplanationView(journeys: ordered(learned: learned), scores: scores(learned: learned),
                                       arriveBy: results.arriveBy,
                                       weatherOn: preferences.wrappedValue.avoidsRain || preferences.wrappedValue.avoidsIce)
            }
        }
    }

    private static func hasLeft(_ journey: Journey, at now: Date) -> Bool {
        guard let first = journey.transitLegs.first, let leaves = first.departure ?? first.plannedDeparture else { return false }
        return leaves < now.addingTimeInterval(-30)
    }

    /// A list for "Now" that was searched a while ago is searched again on coming back to it. One with
    /// earlier or later connections added is kept longer, as searching again would drop them.
    private func refreshIfOld() {
        guard timeMode == .now, path.isEmpty, !results.isLoading, let searched = results.query, searched == query,
              let loaded = results.loadedAt, Date.now.timeIntervalSince(loaded) > (results.hasMore ? 30 * 60 : 120) else { return }
        search(isNew: false)
    }

    private func boardingHint(for journey: Journey) -> String? {
        let database = exitStore.database
        if hints.revision != exitStore.revision {
            hints.revision = exitStore.revision
            hints.known = [:]
        }
        if let known = hints.known[journey.id] { return known }
        let advice = BoardingAdvisor.advice(for: journey, database: database)
        let option = advice.keys.min().flatMap { advice[$0]?.recommended }
        let hint = option.map { "Board \($0.section.displayName.lowercased())" }
        hints.known[journey.id] = .some(hint)
        return hint
    }

    // MARK: Actions

    /// Starts from where you are, unless a start is already chosen.
    private func defaultStart() {
        // It moves with you until a search is on the screen, which looks the position up again itself.
        if from?.isCurrentLocation == true, results.query == nil, let here = location.coordinate { from = .currentLocation(here) }
        guard !startDefaulted else { return }
        if from != nil || router.pendingTrip != nil { startDefaulted = true; return }
        guard let here = location.coordinate else { return }
        startDefaulted = true
        from = .currentLocation(here)
    }

    private func takePendingTrip() {
        guard let trip = router.pendingTrip else { return }
        startDefaulted = true
        router.pendingTrip = nil
        from = trip.from
        to = trip.to
        stops = []
        timeMode = .now
        path = []
        // Without a start (no position known) it is asked for first.
        guard trip.from != nil else { editing = .from; return }
        Task {
            // Let the onChange(of: from/to) reset run first.
            await Task.yield()
            search()
        }
    }

    private func clearResults() {
        // The search for these places has already begun.
        if let searched = results.query, let query, searched.samePlaces(as: query) { return }
        results.clear()
    }

    private var when: RouteSearch.When {
        switch timeMode {
        case .now: return .now
        case .departAt: return .depart(date)
        case .arriveBy: return .arrive(date)
        }
    }

    private func learnedPreferences() -> [String: LearnedPreference] {
        guard preferences.wrappedValue.putsLearnedFirst, !takenTrips.trips.isEmpty else { return [:] }
        let index = takenTrips.routeIndex
        var result: [String: LearnedPreference] = [:]
        for journey in results.journeys {
            if let preference = LearnedRoutes.preference(for: journey, in: index) { result[journey.id] = preference }
        }
        return result
    }

    private func ordered(learned: [String: LearnedPreference]) -> [Journey] {
        JourneyRanking.order(results.journeys, weatherMinutes: results.weatherExposure(preferences.wrappedValue), learned: learned,
                             learnedFirst: preferences.wrappedValue.putsLearnedFirst, arriveBy: results.arriveBy)
    }

    /// Connections whose change the live times miss by a minute or two, each placed after the
    /// connection it was made from, so the ranking of the real ones stays as it is.
    private func withNearMisses(_ list: [Journey]) -> [Journey] {
        var result = list
        for miss in TransferRisks.nearMisses(in: results.journeys) {
            guard let base = miss.transferRisk?.baseJourneyId, let index = result.firstIndex(where: { $0.id == base })
            else { continue }
            var at = index + 1
            // After the ones already put there, earliest first.
            while at < result.count, result[at].transferRisk?.baseJourneyId == base,
                  (result[at].arrival ?? .distantFuture) <= (miss.arrival ?? .distantFuture) { at += 1 }
            result.insert(miss, at: at)
        }
        return result
    }

    private func scores(learned: [String: LearnedPreference]) -> [String: JourneyRanking.Score] {
        JourneyRanking.scores(results.journeys, weatherMinutes: results.weatherExposure(preferences.wrappedValue), learned: learned,
                              learnedFirst: preferences.wrappedValue.putsLearnedFirst, arriveBy: results.arriveBy)
    }

    private func rainTag(for journey: Journey) -> String? {
        guard preferences.wrappedValue.avoidsRain, results.rainMinutes.values.contains(where: { $0 >= 1 }),
              let minutes = results.rainMinutes[journey.id] else { return nil }
        let rounded = Int(minutes.rounded())
        return rounded < 1 ? "Dry walk" : "\(rounded) min walking in rain"
    }

    private func iceTag(for journey: Journey) -> String? {
        guard preferences.wrappedValue.avoidsIce, results.iceMinutes.values.contains(where: { $0 >= 1 }),
              let minutes = results.iceMinutes[journey.id], minutes >= 1 else { return nil }
        return "\(Int(minutes.rounded())) min walking on ice or snow"
    }

    /// The search as it stands on the screen, once it has a start and an end.
    private var query: RouteSearch.Query? {
        guard let from, let to else { return nil }
        return .init(from: from, to: to, stops: stops, when: when, preferences: preferences.wrappedValue, vbbOnly: vbbOnly)
    }

    /// The options, time or a stay changed: search again, a moment later so that several changes make one search.
    private func optionsChanged(after delay: Double = 0.4) {
        guard let searched = results.query, searched != query else { return }
        search(after: delay, isNew: false)
    }

    /// Starts a search and drops the one under way.
    /// - Parameter isNew: false when the same trip is searched with other options, which isn't another use of the places.
    private func search(after delay: Double = 0, isNew: Bool = true) {
        expireFilters()
        guard let query else { return }
        if isNew { history.record(from: query.from, to: query.to) }
        oldPosition = nil
        results.start(query, client: client, weather: weather, after: delay, locate: {
            let here = await location.current()
            oldPosition = location.updatedAt.flatMap { Date.now.timeIntervalSince($0) > 120 ? $0 : nil }
            return here
        }) { moved in
            // Set together with the search, so that the new position doesn't clear its results.
            from = moved.from
            to = moved.to
        }
    }
}

import SwiftUI
import TransitKit

struct TripPlannerView: View {
    enum Field: String, Identifiable {
        case from, to
        var id: String { rawValue }
    }

    enum TimeMode: String, CaseIterable, Identifiable {
        case now = "Now", departAt = "Depart", arriveBy = "Arrive"
        var id: String { rawValue }
    }

    @Environment(\.bvgClient) private var client
    @Environment(WalkingStore.self) private var walking
    @Environment(TripHistory.self) private var history
    @Environment(AppRouter.self) private var router
    @Environment(ExitStore.self) private var exitStore
    @Environment(LocationProvider.self) private var location
    /// The start is filled with the current position once, when the screen first has one.
    @State private var startDefaulted = false

    @State private var from: Place?
    @State private var to: Place?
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

    @State private var journeys: [Journey] = []
    /// Minutes of walking in rain per journey, when "Walk less in rain" is on and rain is forecast.
    @State private var rainMinutes: [String: Double] = [:]
    /// Minutes of walking where ice or snow is likely, per journey, when "Walk less on ice and snow" is on.
    @State private var iceMinutes: [String: Double] = [:]
    @Environment(TakenTripStore.self) private var takenTrips
    @Environment(WeatherStore.self) private var weather
    @State private var earlierRef: String?
    @State private var laterRef: String?
    @State private var isLoading = false
    /// Set while the connections shown are an earlier answer to the same search, until the new one arrives.
    @State private var savedAt: Date?
    @State private var showingWhy = false
    @State private var error: String?
    @State private var path: [Journey] = []
    /// The search or page under way. A new search replaces it, so that a slow old answer can't
    /// overwrite the newer one.
    @State private var running: Task<Void, Never>?
    /// What the connections shown (or being loaded) were searched with.
    @State private var searched: Searched?
    @State private var hints = BoardingHints()

    private struct Searched: Equatable {
        var from: Place
        var to: Place
        var preferences: ConnectionPreferences
        var vbbOnly: Bool
    }

    /// Where to board per connection, kept between redraws.
    private final class BoardingHints {
        var known: [String: String?] = [:]
        /// The exit data they were made from.
        var revision = -1
    }

    var body: some View {
        NavigationStack(path: $path) {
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
                    if let error {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .glassPanel(cornerRadius: 20)
                    }
                    results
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
                PlaceSearchView(title: field == .from ? "From" : "To") { place in
                    if field == .from { from = place; startDefaulted = true } else { to = place }
                }
            }
            .onChange(of: from) { _, _ in clearResults() }
            .onChange(of: to) { _, _ in clearResults() }
            .onChange(of: vbbOnly) { _, _ in optionsChanged() }
            .onChange(of: preferencesData) { _, _ in optionsChanged() }
            .sheet(isPresented: $showingOptions) { RouteOptionsView(preferences: preferences) }
            .onChange(of: router.pendingTrip) { _, _ in takePendingTrip() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { expireFilters() } }
            .onAppear {
                expireFilters()
                takePendingTrip()
                if from == nil, !startDefaulted { location.request() }
                defaultStart()
            }
            .onChange(of: location.coordinate) { _, _ in defaultStart() }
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
            HStack {
                endpointRow(place: to, placeholder: "To", field: .to) {
                    Image(systemName: "mappin").foregroundStyle(.red)
                }
                .accessibilityIdentifier("toField")
                Button {
                    let previousFrom = from
                    from = to
                    to = previousFrom
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassCapsule()
                .accessibilityLabel("Swap")
                .disabled(from == nil && to == nil)
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
        .glassPanel(cornerRadius: 26)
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
                if isLoading { ProgressView().tint(.white) } else { Text("Search").bold() }
                Spacer()
            }
            .frame(height: 48)
            .foregroundStyle(.white)
            // The empty parts of a plain button don't take taps unless the shape says so.
            .contentShape(Capsule())
            .glassCapsule(tint: .blue)
        }
        .buttonStyle(.plain)
        .disabled(from == nil || to == nil || isLoading)
        .opacity(from == nil || to == nil ? 0.5 : 1)
        .accessibilityIdentifier("searchButton")
    }

    @ViewBuilder private var results: some View {
        if !journeys.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let savedAt {
                    Label {
                        Text("Saved ") + Text(savedAt, style: .relative) + Text(isLoading ? " ago · updating" : " ago · couldn't update")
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
                if earlierRef != nil {
                    Button("Earlier") { page(earlier: true) }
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
                        JourneyRow(journey: journey, boardingHint: boardingHint(for: journey),
                                   tag: lastTrain?.last == journey ? "Last train" : (LastTrain.needsNightLine(journey) ? "Night line" : nil),
                                   habitTag: learned[journey.id]?.tag,
                                   rainTag: rainTag(for: journey),
                                   iceTag: iceTag(for: journey),
                                   riskNote: journey.transferRisk?.message)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassPanel(cornerRadius: 22)
                            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("journeyRow")
                }
                if laterRef != nil {
                    Button("Later") { page(earlier: false) }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .sheet(isPresented: $showingWhy) {
                let learned = learnedPreferences()
                RankingExplanationView(journeys: ordered(learned: learned), scores: scores(learned: learned),
                                       arriveBy: timeMode == .arriveBy,
                                       weatherOn: preferences.wrappedValue.avoidsRain || preferences.wrappedValue.avoidsIce)
            }
        }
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
        timeMode = .now
        Task {
            // Let the onChange(of: from/to) reset run first.
            await Task.yield()
            search()
        }
    }

    private func clearResults() {
        // The search for these two places has already begun.
        if let searched, searched.from == from, searched.to == to { return }
        running?.cancel()
        isLoading = false
        searched = nil
        journeys = []
        earlierRef = nil
        laterRef = nil
        savedAt = nil
        error = nil
    }

    private var timeReference: BVGClient.TimeReference? {
        switch timeMode {
        case .now: return nil
        case .departAt: return .departure(date)
        case .arriveBy: return .arrival(date)
        }
    }

    private var excluded: Set<Product> { vbbOnly ? [.express] : [] }

    private func learnedPreferences() -> [String: LearnedPreference] {
        guard preferences.wrappedValue.putsLearnedFirst, !takenTrips.trips.isEmpty else { return [:] }
        let index = takenTrips.routeIndex
        var result: [String: LearnedPreference] = [:]
        for journey in journeys {
            if let preference = LearnedRoutes.preference(for: journey, in: index) { result[journey.id] = preference }
        }
        return result
    }

    /// Minutes walking in rain or on ice per connection, when those options are on.
    private var weatherExposure: [String: Double]? {
        let prefs = preferences.wrappedValue
        guard prefs.avoidsRain || prefs.avoidsIce else { return nil }
        var result: [String: Double] = [:]
        for journey in journeys {
            result[journey.id] = (prefs.avoidsRain ? rainMinutes[journey.id] ?? 0 : 0) + (prefs.avoidsIce ? iceMinutes[journey.id] ?? 0 : 0)
        }
        return result
    }

    private func ordered(learned: [String: LearnedPreference]) -> [Journey] {
        JourneyRanking.order(journeys, weatherMinutes: weatherExposure, learned: learned,
                             learnedFirst: preferences.wrappedValue.putsLearnedFirst, arriveBy: timeMode == .arriveBy)
    }

    /// Connections whose change the live times miss by a minute or two, each placed after the
    /// connection it was made from, so the ranking of the real ones stays as it is.
    private func withNearMisses(_ list: [Journey]) -> [Journey] {
        var result = list
        for miss in TransferRisks.nearMisses(in: journeys) {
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
        JourneyRanking.scores(journeys, weatherMinutes: weatherExposure, learned: learned,
                              learnedFirst: preferences.wrappedValue.putsLearnedFirst, arriveBy: timeMode == .arriveBy)
    }

    private func rainTag(for journey: Journey) -> String? {
        guard preferences.wrappedValue.avoidsRain, !rainMinutes.isEmpty, rainMinutes.values.contains(where: { $0 >= 1 }),
              let minutes = rainMinutes[journey.id] else { return nil }
        let rounded = Int(minutes.rounded())
        return rounded < 1 ? "Dry walk" : "\(rounded) min walking in rain"
    }

    private func iceTag(for journey: Journey) -> String? {
        guard preferences.wrappedValue.avoidsIce, iceMinutes.values.contains(where: { $0 >= 1 }),
              let minutes = iceMinutes[journey.id], minutes >= 1 else { return nil }
        return "\(Int(minutes.rounded())) min walking on ice or snow"
    }

    /// Looks up the weather where the trip starts and where its walks happen, and measures each
    /// connection's walking in rain, and on ice and snow.
    private func updateRain() async {
        let prefs = preferences.wrappedValue
        // The weather now arrives after the list: a newer search must not get this one's badges.
        let shown = journeys
        // What is known about connections still shown stays, so the list doesn't jump about.
        let ids = Set(shown.map(\.id))
        rainMinutes = rainMinutes.filter { ids.contains($0.key) }
        iceMinutes = iceMinutes.filter { ids.contains($0.key) }
        let isCurrent = { journeys.map(\.id) == shown.map(\.id) }
        guard prefs.avoidsRain || prefs.avoidsIce, let place = from?.coordinate,
              let forecast = await weather.forecast(near: place) else { return }
        // Each walk is measured with the weather where it happens: a walk at the far end can differ from the start.
        func cell(_ coordinate: Coordinate) -> String {
            let point = LocationPrecision.km1.apply(to: coordinate)
            return String(format: "%.4f,%.4f", point.latitude, point.longitude)
        }
        var local: [String: Forecast] = [:]
        var localAlerts: [String: [WinterAlert]] = [:]
        var places: [String: Coordinate] = [:]
        for leg in shown.flatMap(\.legs) where leg.walking {
            if let c = leg.origin.coordinate { places[cell(c)] = c }
        }
        // All places at once rather than one after another.
        let wantsAlerts = prefs.avoidsIce
        let store = weather
        await withTaskGroup(of: (String, Forecast?, [WinterAlert]?).self) { group in
            for (key, coordinate) in places.prefix(6) {
                group.addTask {
                    let found = await store.forecast(near: coordinate)
                    let alerts: [WinterAlert]? = wantsAlerts ? await store.alerts(near: coordinate) : nil
                    return (key, found, alerts)
                }
            }
            for await (key, found, alerts) in group {
                if let found { local[key] = found }
                if let alerts { localAlerts[key] = alerts }
            }
        }
        guard isCurrent() else { return }
        if prefs.avoidsRain {
            rainMinutes = Dictionary(shown.map { journey in
                (journey.id, JourneyRanking.rainMinutes(journey, forecast: forecast) { leg in
                    leg.origin.coordinate.flatMap { local[cell($0)] }
                })
            }, uniquingKeysWith: { first, _ in first })
        }
        if prefs.avoidsIce, WeatherStore.winterEnabled {
            let startAlerts = await weather.alerts(near: place)
            guard isCurrent() else { return }
            iceMinutes = Dictionary(shown.map { journey in
                (journey.id, JourneyRanking.riskyWalkMinutes(
                    journey,
                    forecast: { leg in leg.origin.coordinate.flatMap { local[cell($0)] } ?? forecast },
                    alerts: { leg in leg.origin.coordinate.flatMap { localAlerts[cell($0)] } ?? startAlerts }))
            }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The options changed: search again, a moment later so that several changes make one search.
    private func optionsChanged() {
        guard let searched, searched.vbbOnly != vbbOnly || searched.preferences != preferences.wrappedValue else { return }
        search(after: 0.4, isNew: false)
    }

    /// Starts a search and drops the one under way.
    /// - Parameter isNew: false when the same trip is searched with other options, which isn't another use of the places.
    private func search(after delay: Double = 0, isNew: Bool = true) {
        guard let from, let to else { return }
        expireFilters()
        if let searched, searched.from != from || searched.to != to {
            journeys = []
            earlierRef = nil
            laterRef = nil
            savedAt = nil
        }
        error = nil
        searched = Searched(from: from, to: to, preferences: preferences.wrappedValue, vbbOnly: vbbOnly)
        isLoading = true
        if isNew { history.record(from: from, to: to) }
        running?.cancel()
        running = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            await load(from: from, to: to)
        }
    }

    /// Each connection once: the list and the weather badges tell them apart by their id.
    private static func unique(_ journeys: [Journey]) -> [Journey] {
        var seen = Set<String>()
        return journeys.filter { seen.insert($0.id).inserted }
    }

    private func load(from: Place, to: Place) async {
        // The same search a moment ago: show that answer straight away while the timetable service replies.
        let cacheKey = JourneyCache.key(from: from, to: to, excluded: excluded, preferences: preferences.wrappedValue)
        if timeMode == .now, journeys.isEmpty, let saved = JourneyCache.saved(for: cacheKey) {
            journeys = saved.journeys
            earlierRef = saved.earlierRef
            laterRef = saved.laterRef
            savedAt = saved.at
            error = nil
        }
        do {
            // Without route shapes: the connection loads them when it is opened.
            let response = try await client.journeys(from: from, to: to, time: timeReference,
                                                     results: preferences.wrappedValue.avoidsRain || preferences.wrappedValue.avoidsIce || !preferences.wrappedValue.mustUse.isEmpty ? 8 : 5, excluding: excluded,
                                                     walkingSpeed: walking.speed, preferences: preferences.wrappedValue,
                                                     remarks: true, tickets: true, maxWalkToStop: walking.maxWalkToStop,
                                                     polylines: false)
            let kept = try await keepingRequiredLines(response, from: from, to: to)
            guard !Task.isCancelled else { return }
            hints.known = [:]
            journeys = Self.unique(kept.journeys)
            earlierRef = kept.earlierRef
            laterRef = kept.laterRef
            savedAt = nil
            if timeMode == .now { JourneyCache.store((kept.journeys, kept.earlierRef, kept.laterRef), for: cacheKey) }
            let required = preferences.wrappedValue.requiredLinesText
            error = kept.journeys.isEmpty
                ? (required.isEmpty ? "No connections found." : "No connection with \(required) in the next few hours.")
                : nil
            // The connections are there: the weather badges and order follow without holding the button.
            isLoading = false
            await updateRain()
        } catch {
            // A newer search has taken over, and shows its own progress and result.
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    /// With required lines, only the connections that ride them are kept, and later departures are
    /// searched until a few are found (or the search has gone on for several hours).
    private func keepingRequiredLines(_ response: JourneysResponse, from: Place, to: Place)
        async throws -> (journeys: [Journey], earlierRef: String?, laterRef: String?) {
        let prefs = preferences.wrappedValue
        guard !prefs.mustUse.isEmpty else { return (response.journeys, response.earlierRef, response.laterRef) }
        var found = response.journeys.filter(prefs.usesRequiredLines)
        var later = response.laterRef
        var rounds = 0
        while found.count < 3, let ref = later, rounds < 6 {
            let more: JourneysResponse
            do {
                more = try await client.journeys(from: from, to: to, page: .later(ref), excluding: excluded,
                                                 walkingSpeed: walking.speed, preferences: prefs, remarks: true, tickets: true,
                                                 maxWalkToStop: walking.maxWalkToStop, polylines: false)
            } catch {
                // Better the ones found so far than none; "Later" goes on from here.
                if found.isEmpty || Task.isCancelled { throw error }
                break
            }
            let known = Set(found.map(\.id))
            found += more.journeys.filter { prefs.usesRequiredLines($0) && !known.contains($0.id) }
            later = more.laterRef
            rounds += 1
        }
        return (found, response.earlierRef, later)
    }

    private func page(earlier: Bool) {
        guard !isLoading, let from, let to, let ref = earlier ? earlierRef : laterRef else { return }
        isLoading = true
        error = nil
        running?.cancel()
        running = Task { await loadPage(earlier: earlier, ref: ref, from: from, to: to) }
    }

    private func loadPage(earlier: Bool, ref: String, from: Place, to: Place) async {
        do {
            let response = try await client.journeys(
                from: from, to: to,
                page: earlier ? .earlier(ref) : .later(ref),
                excluding: excluded,
                walkingSpeed: walking.speed,
                preferences: preferences.wrappedValue,
                remarks: true,
                tickets: true,
                maxWalkToStop: walking.maxWalkToStop,
                polylines: false
            )
            guard !Task.isCancelled else { return }
            let known = Set(journeys.map(\.id))
            let fresh = Self.unique(response.journeys).filter { !known.contains($0.id) && preferences.wrappedValue.usesRequiredLines($0) }
            if earlier {
                journeys.insert(contentsOf: fresh, at: 0)
                earlierRef = response.earlierRef
            } else {
                journeys.append(contentsOf: fresh)
                laterRef = response.laterRef
            }
            isLoading = false
            await updateRain()
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }
}

struct JourneyRow: View {
    let journey: Journey
    var boardingHint: String?
    /// "Last train", "Night line".
    var tag: String?
    /// "You usually take this".
    var habitTag: String?
    /// "6 min walking in rain", "Dry walk".
    var rainTag: String?
    /// "6 min walking on ice or snow".
    var iceTag: String?
    /// For a connection the timetable dropped because a delay makes the change just impossible.
    var riskNote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.duration(journey.duration))
                    .font(.title2.weight(.heavy))
                Spacer()
                Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            // Long journeys have many badges: they wrap to a second row instead of making the card
            // wider than the screen.
            HStack(alignment: .top, spacing: 8) {
                FlowLayout(spacing: 5) {
                    ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                        HStack(spacing: 5) {
                            if index > 0 {
                                Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                            }
                            if leg.walking {
                                Image(systemName: "figure.walk").foregroundStyle(.secondary)
                            } else {
                                LineBadge(line: leg.line, compact: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let boardingHint {
                    Text(boardingHint)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
            }
            FlowLayout(spacing: 6) {
                if let tag {
                    Text(tag)
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.indigo, in: Capsule())
                }
                if let habitTag {
                    Text(habitTag)
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.green, in: Capsule())
                        .accessibilityIdentifier("habitTag")
                }
                if let rainTag {
                    Label(rainTag, systemImage: "cloud.rain.fill")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.blue, in: Capsule())
                        .accessibilityIdentifier("rainTag")
                }
                if let iceTag {
                    Label(iceTag, systemImage: "snowflake")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.cyan.opacity(0.85), in: Capsule())
                        .accessibilityIdentifier("iceTag")
                }
                Text(journey.transfers == 0 ? "Direct" : "\(journey.transfers) change\(journey.transfers == 1 ? "" : "s")")
                if journey.legs.contains(where: \.cancelled) {
                    Label("Part cancelled", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else if let delay = journey.legs.compactMap(\.departureDelay).max(), delay >= 120 {
                    Text("· delays up to \(delay / 60) min").foregroundStyle(.red)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let riskNote {
                Label(riskNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("transferRisk")
            }
            FareLine(journey: journey)
            DisruptionNote(disruptions: journey.disruptions)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

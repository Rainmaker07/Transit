import Foundation
import Observation
import TransitKit

/// The searches behind the Routes tab: what was asked, the connections found, and the weather on their walks.
/// The screen itself only lays them out.
@MainActor
@Observable
final class RouteSearch {
    /// When to travel.
    enum When: Equatable {
        case now, depart(Date), arrive(Date)

        var reference: BVGClient.TimeReference? {
            switch self {
            case .now: return nil
            case let .depart(date): return .departure(date)
            case let .arrive(date): return .arrival(date)
            }
        }
    }

    /// Everything a search depends on. Two equal ones have the same answer.
    struct Query: Equatable {
        var from: Place
        var to: Place
        var stops: [TripStop]
        var when: When
        var preferences: ConnectionPreferences
        var vbbOnly: Bool

        func samePlaces(as other: Query) -> Bool { from == other.from && to == other.to && stops == other.stops }
    }

    private(set) var journeys: [Journey] = []
    private(set) var earlierRef: String?
    private(set) var laterRef: String?
    private(set) var isLoading = false
    /// Set while the connections shown are an earlier answer to the same search, until the new one arrives.
    private(set) var savedAt: Date?
    /// When the connections shown arrived from the timetable.
    private(set) var loadedAt: Date?
    /// Whether "Earlier" or "Later" added connections to the ones first found.
    private(set) var hasMore = false
    private(set) var error: String?
    /// What the connections shown (or being loaded) were searched with.
    private(set) var query: Query?
    /// What the connections shown now answer: while a changed search loads, still the one before.
    private(set) var shown: Query?
    /// Minutes of walking in rain per journey, when "Walk less in rain" is on and rain is forecast.
    private(set) var rainMinutes: [String: Double] = [:]
    /// Minutes of walking where ice or snow is likely, per journey, when "Walk less on ice and snow" is on.
    private(set) var iceMinutes: [String: Double] = [:]

    /// The search or page under way. A new search replaces it, so that a slow old answer can't
    /// overwrite the newer one.
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var client = BVGClient()
    @ObservationIgnored private var weather: WeatherStore?

    /// Whether the list is ordered for arriving by a time: as the connections shown were searched, not as
    /// the switch above them stands.
    var arriveBy: Bool {
        if case .arrive = shown?.when { return true }
        return false
    }

    func clear() {
        running?.cancel()
        isLoading = false
        query = nil
        savedAt = nil
        error = nil
        empty()
    }

    private func empty() {
        journeys = []
        shown = nil
        earlierRef = nil
        laterRef = nil
    }

    /// Starts a search and drops the one under way.
    /// - Parameter locate: gives the present position, for a trip from or to "Current Location".
    func start(_ query: Query, client: BVGClient, weather: WeatherStore, after delay: Double = 0,
               locate: @escaping @MainActor () async -> Coordinate?, moved: @escaping @MainActor (Query) -> Void) {
        self.client = client
        self.weather = weather
        if let shown, !shown.samePlaces(as: query) { empty() }
        savedAt = nil
        error = nil
        self.query = query
        isLoading = true
        running?.cancel()
        running = Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            var query = query
            if query.from.isCurrentLocation || query.to.isCurrentLocation, let here = await locate(), !Task.isCancelled {
                if query.from.isCurrentLocation { query.from = .currentLocation(here) }
                if query.to.isCurrentLocation { query.to = .currentLocation(here) }
                if query != self.query {
                    self.query = query
                    moved(query)
                }
            }
            guard !Task.isCancelled else { return }
            await load(query)
        }
    }

    func page(earlier: Bool) {
        guard !isLoading, let query, let ref = earlier ? earlierRef : laterRef else { return }
        isLoading = true
        error = nil
        running?.cancel()
        running = Task { await loadPage(earlier: earlier, ref: ref, of: query) }
    }

    // MARK: Loading

    private func settings(for query: Query) -> SearchSettings {
        var settings = SearchSettings.saved.with(query.preferences)
        settings.vbbOnly = query.vbbOnly
        return settings
    }

    /// Each connection once: the list and the weather badges tell them apart by their id.
    private static func unique(_ journeys: [Journey]) -> [Journey] {
        var seen = Set<String>()
        return journeys.filter { seen.insert($0.id).inserted }
    }

    private func load(_ query: Query) async {
        let preferences = query.preferences
        // The same search a moment ago: show that answer straight away while the timetable service replies.
        let isCached = query.when == .now && query.stops.isEmpty
        let cacheKey = JourneyCache.key(from: query.from, to: query.to, excluded: query.vbbOnly ? [.express] : [], preferences: preferences)
        if isCached, journeys.isEmpty, let saved = JourneyCache.saved(for: cacheKey) {
            journeys = saved.journeys
            earlierRef = saved.earlierRef
            laterRef = saved.laterRef
            savedAt = saved.at
            shown = query
        }
        do {
            let found: (journeys: [Journey], earlierRef: String?, laterRef: String?)
            if query.stops.isEmpty {
                let wantsChoice = preferences.avoidsRain || preferences.avoidsIce || !preferences.mustUse.isEmpty
                // Without route shapes: the connection loads them when it is opened.
                let response = try await client.journeys(from: query.from, to: query.to, time: query.when.reference,
                                                         results: wantsChoice ? 8 : 5, settings: settings(for: query),
                                                         remarks: true, tickets: true)
                found = try await keepingRequiredLines(response, of: query)
            } else {
                let trips = try await client.journeys(from: query.from, to: query.to, stops: query.stops,
                                                      time: query.when.reference, settings: settings(for: query))
                found = (trips.filter(preferences.usesRequiredLines), nil, nil)
            }
            guard !Task.isCancelled else { return }
            journeys = Self.unique(found.journeys)
            earlierRef = found.earlierRef
            laterRef = found.laterRef
            savedAt = nil
            loadedAt = .now
            hasMore = false
            shown = query
            if isCached { JourneyCache.store((found.journeys, found.earlierRef, found.laterRef), for: cacheKey) }
            error = found.journeys.isEmpty ? Self.nothingFound(query) : nil
            // The connections are there: the weather badges and order follow without holding the button.
            isLoading = false
            await updateWeather(query)
        } catch {
            // A newer search has taken over, and shows its own progress and result.
            guard !Task.isCancelled else { return }
            // Not the connections of another time or with other options under the new ones.
            if shown != query { empty() }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    private static func nothingFound(_ query: Query) -> String {
        let required = query.preferences.requiredLinesText
        if !query.stops.isEmpty {
            return required.isEmpty ? "No trip with these stops found. Try a shorter stay or another time."
                : "No trip with these stops and \(required) found."
        }
        return required.isEmpty ? "No connections found." : "No connection with \(required) in the next few hours."
    }

    /// With required lines, only the connections that ride them are kept, and further ones are searched
    /// until a few are found (or the search has gone on for several hours): later departures, or for
    /// "arrive by" earlier ones, as later ones would be late.
    private func keepingRequiredLines(_ response: JourneysResponse, of query: Query)
        async throws -> (journeys: [Journey], earlierRef: String?, laterRef: String?) {
        let preferences = query.preferences
        guard !preferences.mustUse.isEmpty else { return (response.journeys, response.earlierRef, response.laterRef) }
        var deadline: Date?
        if case let .arrive(date) = query.when { deadline = date }
        func wanted(_ journey: Journey) -> Bool {
            guard preferences.usesRequiredLines(journey) else { return false }
            guard let deadline, let arrives = journey.arrival else { return true }
            return arrives <= deadline
        }
        var found = response.journeys.filter(wanted)
        var earlier = response.earlierRef
        var later = response.laterRef
        var rounds = 0
        while found.count < 3, let ref = deadline == nil ? later : earlier, rounds < 6 {
            let more: JourneysResponse
            do {
                more = try await client.journeys(from: query.from, to: query.to,
                                                 page: deadline == nil ? .later(ref) : .earlier(ref),
                                                 settings: settings(for: query), remarks: true, tickets: true)
            } catch {
                // Better the ones found so far than none; "Earlier" or "Later" goes on from here.
                if found.isEmpty || Task.isCancelled { throw error }
                break
            }
            let known = Set(found.map(\.id))
            let new = more.journeys.filter { wanted($0) && !known.contains($0.id) }
            if deadline == nil {
                found += new
                later = more.laterRef
            } else {
                found.insert(contentsOf: new, at: 0)
                earlier = more.earlierRef
            }
            rounds += 1
        }
        return (found, earlier, later)
    }

    private func loadPage(earlier: Bool, ref: String, of query: Query) async {
        do {
            let response = try await client.journeys(from: query.from, to: query.to, page: earlier ? .earlier(ref) : .later(ref),
                                                     settings: settings(for: query), remarks: true, tickets: true)
            guard !Task.isCancelled else { return }
            let known = Set(journeys.map(\.id))
            let fresh = Self.unique(response.journeys).filter { !known.contains($0.id) && query.preferences.usesRequiredLines($0) }
            if earlier {
                journeys.insert(contentsOf: fresh, at: 0)
                earlierRef = response.earlierRef
            } else {
                journeys.append(contentsOf: fresh)
                laterRef = response.laterRef
            }
            hasMore = true
            isLoading = false
            await updateWeather(query)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    // MARK: Weather

    /// Minutes walking in rain or on ice per connection, when those options are on.
    func weatherExposure(_ preferences: ConnectionPreferences) -> [String: Double]? {
        guard preferences.avoidsRain || preferences.avoidsIce else { return nil }
        var result: [String: Double] = [:]
        for journey in journeys {
            result[journey.id] = (preferences.avoidsRain ? rainMinutes[journey.id] ?? 0 : 0)
                + (preferences.avoidsIce ? iceMinutes[journey.id] ?? 0 : 0)
        }
        return result
    }

    /// Looks up the weather where the trip starts and where its walks happen, and measures each
    /// connection's walking in rain, and on ice and snow.
    private func updateWeather(_ query: Query) async {
        // The weather arrives after the list: a newer search must not get this one's badges.
        let shown = journeys
        // What is known about connections still shown stays, so the list doesn't jump about.
        let ids = Set(shown.map(\.id))
        rainMinutes = rainMinutes.filter { ids.contains($0.key) }
        iceMinutes = iceMinutes.filter { ids.contains($0.key) }
        let isCurrent = { self.journeys.map(\.id) == shown.map(\.id) }
        let preferences = query.preferences
        guard preferences.avoidsRain || preferences.avoidsIce, let weather, let place = query.from.coordinate,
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
        let wantsAlerts = preferences.avoidsIce
        await withTaskGroup(of: (String, Forecast?, [WinterAlert]?).self) { group in
            for (key, coordinate) in places.prefix(6) {
                group.addTask {
                    let found = await weather.forecast(near: coordinate)
                    let alerts: [WinterAlert]? = wantsAlerts ? await weather.alerts(near: coordinate) : nil
                    return (key, found, alerts)
                }
            }
            for await (key, found, alerts) in group {
                if let found { local[key] = found }
                if let alerts { localAlerts[key] = alerts }
            }
        }
        guard isCurrent() else { return }
        if preferences.avoidsRain {
            rainMinutes = Dictionary(shown.map { journey in
                (journey.id, JourneyRanking.rainMinutes(journey, forecast: forecast) { leg in
                    leg.origin.coordinate.flatMap { local[cell($0)] }
                })
            }, uniquingKeysWith: { first, _ in first })
        }
        if preferences.avoidsIce, WeatherStore.winterEnabled {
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
}

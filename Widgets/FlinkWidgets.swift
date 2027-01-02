@preconcurrency import ActivityKit
import AppIntents
import SwiftUI
import TransitKit
import WidgetKit

@main
struct FlinkWidgets: WidgetBundle {
    var body: some Widget {
        DeparturesWidget()
        ConnectionWidget()
        TripLiveActivity()
    }
}

// MARK: Stops to choose from

/// A stop picked in the widget's settings. The id carries the name, so the widget can show it
/// without asking the timetable.
struct StopEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Stop"
    static let defaultQuery = StopQuery()

    let id: String

    init(stopId: String, name: String) { id = "\(stopId)|\(name)" }
    init(id: String) { self.id = id }

    var stopId: String { String(id.split(separator: "|", maxSplits: 1).first ?? "") }
    var name: String { id.split(separator: "|", maxSplits: 1).dropFirst().first.map(String.init) ?? stopId }
    var place: Place { Place(kind: .stop, id: stopId, name: name) }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    /// Not a stop of its own: whichever is nearest when the widget is drawn.
    static let nearest = StopEntity(stopId: "nearest", name: "Nearest station")
    var isNearest: Bool { stopId == Self.nearest.stopId }

    static let alexanderplatz = StopEntity(stopId: "900100003", name: "S+U Alexanderplatz")
    static let hauptbahnhof = StopEntity(stopId: "900003201", name: "S+U Berlin Hauptbahnhof")
    static let suggestions: [StopEntity] = [
        nearest, alexanderplatz, hauptbahnhof,
        StopEntity(stopId: "900100001", name: "S+U Friedrichstr."),
        StopEntity(stopId: "900023201", name: "S+U Zoologischer Garten"),
        StopEntity(stopId: "900120003", name: "S Ostkreuz"),
        StopEntity(stopId: "900007102", name: "S+U Gesundbrunnen"),
        StopEntity(stopId: "900058101", name: "S Südkreuz"),
        StopEntity(stopId: "900078101", name: "U Hermannplatz"),
    ]
}

struct StopQuery: EntityStringQuery {
    func entities(for identifiers: [StopEntity.ID]) async throws -> [StopEntity] {
        identifiers.map(StopEntity.init(id:))
    }

    func entities(matching string: String) async throws -> [StopEntity] {
        let places = try await BVGClient().searchLocations(string, results: 10, stopsOnly: true)
        return places.filter(\.isStop).map { StopEntity(stopId: $0.id, name: $0.name) }
    }

    func suggestedEntities() async throws -> [StopEntity] { StopEntity.suggestions }
}

// MARK: Departures

struct DeparturesIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Departures"
    static let description = IntentDescription("The next departures from the nearest station, or a stop you pick.")

    @Parameter(title: "Stop")
    var stop: StopEntity?
}

struct DeparturesEntry: TimelineEntry {
    let date: Date
    let stopName: String
    let departures: [Departure]
    var failed = false
    /// Why there is no stop to show.
    var note: String?
}

struct DeparturesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DeparturesEntry {
        DeparturesEntry(date: .now, stopName: "S+U Alexanderplatz", departures: GlanceSamples.departures())
    }

    func snapshot(for configuration: DeparturesIntent, in context: Context) async -> DeparturesEntry {
        if context.isPreview { return placeholder(in: context) }
        return await entries(for: configuration).first ?? placeholder(in: context)
    }

    func timeline(for configuration: DeparturesIntent, in context: Context) async -> Timeline<DeparturesEntry> {
        let list = await entries(for: configuration)
        // Without an answer, sooner again.
        let wait: Double = list.first?.failed == true ? 5 : 15
        return Timeline(entries: list, policy: .after(.now.addingTimeInterval(wait * 60)))
    }

    /// One entry a minute for the next hour, each without the departures gone by then. iOS often reloads
    /// a widget later than asked, and until then the countdown must go on.
    private func entries(for configuration: DeparturesIntent) async -> [DeparturesEntry] {
        var stop = configuration.stop ?? .nearest
        if stop.isNearest {
            guard let found = await Self.nearestStop() else {
                return [DeparturesEntry(date: .now, stopName: stop.name, departures: [], failed: true,
                                        note: "Allow Flink your location, or edit this widget and pick a stop.")]
            }
            stop = found
        }
        guard let departures = try? await BVGClient().departures(stopId: stop.stopId, duration: 60, results: 60) else {
            return [DeparturesEntry(date: .now, stopName: stop.name, departures: [], failed: true)]
        }
        let sorted = departures.sorted { ($0.bestTime ?? .distantFuture) < ($1.bestTime ?? .distantFuture) }
        let start = Date.now
        let entries = (0..<60).map { minute in
            let date = start.addingTimeInterval(Double(minute * 60))
            let coming = sorted.filter { ($0.bestTime ?? .distantPast) > date.addingTimeInterval(-30) }
            return DeparturesEntry(date: date, stopName: stop.name, departures: Array(coming.prefix(8)))
        }
        // Not "nothing leaves" only because what was loaded has run out.
        let filled = entries.filter { !$0.departures.isEmpty }
        return filled.isEmpty ? Array(entries.prefix(1)) : filled
    }
}

extension DeparturesProvider {
    private static let lastKey = "lastNearestStop"

    /// The station nearest to the phone, or the one found last time when that can't be told now.
    static func nearestStop() async -> StopEntity? {
        if let here = await WidgetLocation().current(),
           let stops = try? await BVGClient().nearbyStops(near: here, results: 12, maxDistance: 2000),
           let stop = NearestStop.choose(from: stops) {
            let entity = StopEntity(stopId: stop.id, name: stop.name)
            UserDefaults.standard.set(entity.id, forKey: lastKey)
            return entity
        }
        return UserDefaults.standard.string(forKey: lastKey).map(StopEntity.init(id:))
    }
}

struct DeparturesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "departures", intent: DeparturesIntent.self, provider: DeparturesProvider()) { entry in
            DeparturesWidgetView(stopName: entry.stopName, departures: entry.departures, now: entry.date, failed: entry.failed,
                                 note: entry.note)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Departures")
        .description("The next departures from the nearest station, or a stop you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

// MARK: Connection

struct ConnectionIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Connection"
    static let description = IntentDescription("The next connections between two stops.")

    @Parameter(title: "From")
    var from: StopEntity?

    @Parameter(title: "To")
    var to: StopEntity?
}

struct ConnectionEntry: TimelineEntry {
    let date: Date
    let from: String
    let to: String
    let journeys: [Journey]
    var failed = false
}

struct ConnectionProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ConnectionEntry {
        ConnectionEntry(date: .now, from: "Hermannplatz", to: "Alexanderplatz", journeys: GlanceSamples.journeys())
    }

    func snapshot(for configuration: ConnectionIntent, in context: Context) async -> ConnectionEntry {
        if context.isPreview { return placeholder(in: context) }
        return await entries(for: configuration).first ?? placeholder(in: context)
    }

    func timeline(for configuration: ConnectionIntent, in context: Context) async -> Timeline<ConnectionEntry> {
        let list = await entries(for: configuration)
        // Without an answer, sooner again.
        let wait: Double = list.first?.failed == true ? 5 : 15
        return Timeline(entries: list, policy: .after(.now.addingTimeInterval(wait * 60)))
    }

    private func entries(for configuration: ConnectionIntent) async -> [ConnectionEntry] {
        let from = configuration.from ?? AppGroup.commuteFrom.map(StopEntity.init(id:))
            ?? StopEntity(stopId: "900078101", name: "U Hermannplatz")
        let to = configuration.to ?? AppGroup.commuteTo.map(StopEntity.init(id:)) ?? .alexanderplatz
        guard let response = try? await BVGClient().journeys(from: from.place, to: to.place, settings: AppGroup.search) else {
            return [ConnectionEntry(date: .now, from: from.name, to: to.name, journeys: [], failed: true)]
        }
        let start = Date.now
        let entries = (0..<60).map { minute in
            let date = start.addingTimeInterval(Double(minute * 60))
            return ConnectionEntry(date: date, from: from.name, to: to.name,
                                   journeys: response.journeys.filter { ($0.departure ?? .distantPast) > date })
        }
        let filled = entries.filter { !$0.journeys.isEmpty }
        return filled.isEmpty ? Array(entries.prefix(1)) : filled
    }
}

struct ConnectionWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "connection", intent: ConnectionIntent.self, provider: ConnectionProvider()) { entry in
            ConnectionWidgetView(from: entry.from, to: entry.to, journeys: entry.journeys, now: entry.date, failed: entry.failed)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Connection")
        .description("When the next trains and buses go between two stops.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

// MARK: Live Activity

struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripActivityView(destination: context.attributes.destination, state: context.state, isStale: context.isStale)
        } dynamicIsland: { context in
            let ride = context.state.currentRide(at: .now)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if let ride { LineBadge(line: ride.lineValue) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.arrival, style: .time).font(.headline).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let ride {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ride.departure > .now ? "\(ShortName.withoutCity(ride.from)) · \(ride.departure.formatted(date: .omitted, time: .shortened))"
                                                       : "Get off at \(ShortName.withoutCity(ride.to))")
                                .font(.headline)
                            if let hint = ride.departure > .now ? ride.hint : ride.exit.map({ "Exit: \($0)" }) {
                                Text(hint).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } compactLeading: {
                if let ride { LineBadge(line: ride.lineValue, compact: true) }
            } compactTrailing: {
                if let ride {
                    Text(timerInterval: Date.now...max(.now, ride.departure > .now ? ride.departure : ride.arrival), countsDown: true)
                        .monospacedDigit()
                        .frame(maxWidth: 52)
                        .minimumScaleFactor(0.5)
                }
            } minimal: {
                Image(systemName: "tram.fill")
            }
        }
        .withWatchLayout()
    }
}

private extension WidgetConfiguration {
    /// A layout of its own in the Smart Stack of an Apple Watch with watchOS 11 or later.
    func withWatchLayout() -> some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            return self.supplementalActivityFamilies([.small])
        }
        return self
    }
}

/// The lock screen view, or the small one on the watch.
private struct TripActivityView: View {
    let destination: String
    let state: TripActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if #available(iOS 18.0, *) {
            TripActivityFamilyView(destination: destination, state: state, isStale: isStale)
        } else {
            TripLockScreenView(destination: destination, state: state, isStale: isStale)
                .activityBackgroundTint(Color.black.opacity(0.25))
        }
    }
}

@available(iOS 18.0, *)
private struct TripActivityFamilyView: View {
    let destination: String
    let state: TripActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            // Solid: in the Smart Stack the cards behind would show through.
            TripWatchActivityView(state: state)
                .activityBackgroundTint(Color.black)
        } else {
            TripLockScreenView(destination: destination, state: state, isStale: isStale)
                .activityBackgroundTint(Color.black.opacity(0.25))
        }
    }
}

/// The trip in the watch's Smart Stack: the line, where to board or get off, and the countdown to it.
private struct TripWatchActivityView: View {
    let state: TripActivityAttributes.ContentState
    var now: Date = .now

    var body: some View {
        if let ride = state.currentRide(at: now) {
            let boards = ride.departure > now
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    LineBadge(line: ride.lineValue, compact: true)
                    Text(boards ? "Board in" : "Get off in").font(.caption.weight(.semibold))
                    Spacer(minLength: 2)
                    Text(timerInterval: now...max(now, boards ? ride.departure : ride.arrival), countsDown: true)
                        .font(.headline.weight(.heavy))
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .minimumScaleFactor(0.6)
                }
                if ride.cancelled {
                    Text("Cancelled – open Flink").font(.caption.bold()).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(boards ? ride.from : ride.to).font(.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if let detail = boards ? ride.platform.map({ "Platform \($0)" }) : ride.exit.map({ "Exit: \($0)" }) {
                        Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(8)
        }
    }
}

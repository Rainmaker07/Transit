import AppIntents
import SwiftUI
import TransitKit
import WidgetKit

@main
struct FlinkWatchWidgets: WidgetBundle {
    var body: some Widget {
        NextTripWidget()
        StopWidget()
    }
}

private let families: [WidgetFamily] = [.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline]

// MARK: Next trip

/// The trip being followed, else the next connection of your commute, or to Home or Work by the time of day.
struct NextTripIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Next trip"
    static let description = IntentDescription("Your trip under way, or when to leave for the next one.")
}

struct NextTripEntry: TimelineEntry {
    enum Content {
        case step(StepText)
        case connection(title: String, journey: Journey)
        case message(String)
    }

    let date: Date
    let content: Content
}

struct NextTripProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NextTripEntry {
        let start = Date.now.addingTimeInterval(4 * 60 + 20)
        let journey = Journey(legs: [Leg(
            origin: Place(kind: .stop, id: "a", name: "U Hermannplatz"), destination: Place(kind: .stop, id: "b", name: "S+U Alexanderplatz"),
            departure: start, arrival: start.addingTimeInterval(11 * 60), line: Line(name: "U8", product: .subway), direction: "Wittenau"
        )])
        return NextTripEntry(date: .now, content: .connection(title: "Work", journey: journey))
    }

    func snapshot(for configuration: NextTripIntent, in context: Context) async -> NextTripEntry {
        if context.isPreview { return placeholder(in: context) }
        return await load().entries.first ?? placeholder(in: context)
    }

    func timeline(for configuration: NextTripIntent, in context: Context) async -> Timeline<NextTripEntry> {
        let (entries, wait) = await load()
        return Timeline(entries: entries, policy: .after(.now.addingTimeInterval(wait * 60)))
    }

    func recommendations() -> [AppIntentRecommendation<NextTripIntent>] {
        [AppIntentRecommendation(intent: NextTripIntent(), description: "Next trip")]
    }

    /// The entries, and after how many minutes to look again.
    private func load() async -> (entries: [NextTripEntry], wait: Double) {
        let state = WatchData.state
        let now = Date.now
        if let trip = WatchData.followed?.trip {
            guard let journey = try? await BVGClient().refreshJourney(token: trip.token, keeping: trip.walks,
                                                                   known: trip.snapshot?.journey) else {
                return ([NextTripEntry(date: now, content: .message("To \(trip.destination), arrive \(Format.time(trip.arrival))"))], 5)
            }
            // One entry per step: the countdown runs by itself in between.
            var entries = [entry(at: now, journey, trip, state)]
            for end in TripStep.steps(of: journey, speed: state.speed).compactMap(\.end) where end > now {
                entries.append(entry(at: end.addingTimeInterval(1), journey, trip, state))
            }
            return (entries, 10)
        }
        guard let next = state.nextTrip(at: now) else {
            return ([NextTripEntry(date: now, content: .message("Set Home and Work in Flink on your iPhone"))], 60)
        }
        guard let journeys = try? await WatchData.connections(from: next.from, to: next.to, upcoming: next.upcoming, state: state) else {
            return ([NextTripEntry(date: now, content: .message("Couldn't load connections"))], 5)
        }
        let entries = (0..<60).compactMap { minute -> NextTripEntry? in
            let date = now.addingTimeInterval(Double(minute * 60))
            guard let journey = journeys.first(where: { ($0.departure ?? .distantPast) > date && !$0.transitLegs.contains(where: \.cancelled) })
            else { return nil }
            return NextTripEntry(date: date, content: .connection(title: next.title, journey: journey))
        }
        guard !entries.isEmpty else { return ([NextTripEntry(date: now, content: .message("No connection found"))], 15) }
        return (entries, 20)
    }

    private func entry(at date: Date, _ journey: Journey, _ trip: WatchState.Trip, _ state: WatchState) -> NextTripEntry {
        let step = TripStep.current(on: journey, speed: state.speed, at: date)
        return NextTripEntry(date: date, content: .step(StepText(step, journey: journey, trip: trip, now: date)))
    }
}

struct NextTripWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "watchNextTrip", intent: NextTripIntent.self, provider: NextTripProvider()) { entry in
            NextTripWidgetView(entry: entry).containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Next trip")
        .description("Your trip under way, or when to leave for the next one.")
        .supportedFamilies(families)
    }
}

private struct NextTripWidgetView: View {
    let entry: NextTripEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch entry.content {
        case let .message(text):
            switch family {
            case .accessoryCircular, .accessoryCorner: Image(systemName: "tram.fill").font(.title3)
            default: Text(text).font(.caption)
            }
        case let .step(text): step(text)
        case let .connection(title, journey): connection(title, journey)
        }
    }

    @ViewBuilder
    private func step(_ text: StepText) -> some View {
        let end = text.end.map { max($0, entry.date) } ?? entry.date
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let line = text.line { WidgetLine(line: line) }
                    Text(text.title).font(.caption.weight(.semibold))
                    if text.end != nil {
                        Text(timerInterval: entry.date...end, countsDown: true).font(.headline).monospacedDigit()
                    }
                }
                Text(text.place).font(.caption.weight(.semibold))
                if let detail = text.details.last { Text(detail).font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Text("\(text.title) \(text.end.map { Format.time($0) } ?? "") \(text.place)")
        case .accessoryCorner:
            Image(systemName: text.symbol).font(.title3).widgetLabel {
                Text(timerInterval: entry.date...end, countsDown: true)
            }
        default:
            VStack(spacing: 0) {
                Image(systemName: text.symbol).font(.caption)
                if text.end != nil {
                    Text(timerInterval: entry.date...end, countsDown: true)
                        .font(.caption.bold()).monospacedDigit().multilineTextAlignment(.center).minimumScaleFactor(0.5)
                }
            }
        }
    }

    @ViewBuilder
    private func connection(_ title: String, _ journey: Journey) -> some View {
        let time = Format.relative(journey.departure, now: entry.date)
        let lines = journey.transitLegs.compactMap(\.line)
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(title).font(.caption.weight(.semibold))
                    Spacer(minLength: 2)
                    Text(time).font(.headline).monospacedDigit()
                }
                HStack(spacing: 3) { ForEach(Array(lines.prefix(4).enumerated()), id: \.offset) { WidgetLine(line: $0.element) } }
                Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            SmallCountdown(line: lines.first, time: time, label: title, family: family)
        }
    }
}

// MARK: A stop's departures

/// A stop to pick for the watch face: one you used lately. The id carries the name.
struct WatchStopEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Stop"
    static let defaultQuery = WatchStopQuery()

    let id: String

    init(id: String) { self.id = id }
    init(_ place: Place) { id = "\(place.id)|\(place.name)" }

    var stopId: String { String(id.split(separator: "|", maxSplits: 1).first ?? "") }
    var name: String { id.split(separator: "|", maxSplits: 1).dropFirst().first.map(String.init) ?? stopId }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    static let alexanderplatz = WatchStopEntity(id: "900100003|S+U Alexanderplatz")
    static let hauptbahnhof = WatchStopEntity(id: "900003201|S+U Berlin Hauptbahnhof")

    static var choices: [WatchStopEntity] {
        let recent = WatchData.state.recentStops.prefix(10).map { WatchStopEntity($0) }
        return recent + [alexanderplatz, hauptbahnhof].filter { stop in !recent.contains { $0.stopId == stop.stopId } }
    }
}

struct WatchStopQuery: EntityQuery {
    func entities(for identifiers: [WatchStopEntity.ID]) async throws -> [WatchStopEntity] { identifiers.map { WatchStopEntity(id: $0) } }
    func suggestedEntities() async throws -> [WatchStopEntity] { WatchStopEntity.choices }
}

struct StopIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Departures"
    static let description = IntentDescription("The next departures from a stop.")

    @Parameter(title: "Stop")
    var stop: WatchStopEntity?

    init() {}
    init(stop: WatchStopEntity) { self.stop = stop }
}

struct StopEntry: TimelineEntry {
    let date: Date
    let stopName: String
    let departures: [Departure]
    var failed = false
}

struct StopProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StopEntry {
        let items: [(String, Product, String, Double)] = [("U8", .subway, "Wittenau", 1), ("S5", .suburban, "Strausberg Nord", 3)]
        return StopEntry(date: .now, stopName: "S+U Alexanderplatz", departures: items.map { item in
            Departure(tripId: item.0, when: .now.addingTimeInterval(item.3 * 60 + 20), direction: item.2, line: Line(name: item.0, product: item.1))
        })
    }

    func snapshot(for configuration: StopIntent, in context: Context) async -> StopEntry {
        if context.isPreview { return placeholder(in: context) }
        return await entries(for: configuration).first ?? placeholder(in: context)
    }

    func timeline(for configuration: StopIntent, in context: Context) async -> Timeline<StopEntry> {
        let list = await entries(for: configuration)
        let wait: Double = list.first?.failed == true ? 5 : 20
        return Timeline(entries: list, policy: .after(.now.addingTimeInterval(wait * 60)))
    }

    func recommendations() -> [AppIntentRecommendation<StopIntent>] {
        WatchStopEntity.choices.map { AppIntentRecommendation(intent: StopIntent(stop: $0), description: $0.name) }
    }

    /// One entry a minute, each without the departures gone by then.
    private func entries(for configuration: StopIntent) async -> [StopEntry] {
        let stop = configuration.stop ?? WatchStopEntity.choices.first ?? .alexanderplatz
        let now = Date.now
        guard let found = try? await BVGClient().departures(stopId: stop.stopId, duration: 60, results: 50) else {
            return [StopEntry(date: now, stopName: stop.name, departures: [], failed: true)]
        }
        let sorted = found.filter { !$0.cancelled }.sorted { ($0.bestTime ?? .distantFuture) < ($1.bestTime ?? .distantFuture) }
        let entries = (0..<60).map { minute in
            let date = now.addingTimeInterval(Double(minute * 60))
            return StopEntry(date: date, stopName: stop.name,
                             departures: Array(sorted.filter { ($0.bestTime ?? .distantPast) > date.addingTimeInterval(-30) }.prefix(2)))
        }
        let filled = entries.filter { !$0.departures.isEmpty }
        return filled.isEmpty ? Array(entries.prefix(1)) : filled
    }
}

struct StopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "watchStop", intent: StopIntent.self, provider: StopProvider()) { entry in
            StopWidgetView(entry: entry).containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Departures")
        .description("The next departures from a stop you used lately.")
        .supportedFamilies(families)
    }
}

private struct StopWidgetView: View {
    let entry: StopEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.stopName).font(.caption2.weight(.semibold))
                if entry.departures.isEmpty {
                    Text(entry.failed ? "Couldn't load departures" : "Nothing leaves in the next hour").font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(entry.departures) { departure in
                    HStack(spacing: 4) {
                        if let line = departure.line { WidgetLine(line: line) }
                        Text(departure.direction ?? "").font(.caption2).minimumScaleFactor(0.7)
                        Spacer(minLength: 2)
                        Text(Format.relative(departure.bestTime, now: entry.date)).font(.caption.bold()).monospacedDigit().fixedSize()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let next = entry.departures.first {
            SmallCountdown(line: next.line, time: Format.relative(next.bestTime, now: entry.date), label: entry.stopName, family: family)
        } else {
            Image(systemName: "tram.fill")
        }
    }
}

// MARK: Pieces

/// A line's badge; plain letters on a watch face in one colour, where a filled badge would hide its text.
private struct WidgetLine: View {
    let line: Line
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if mode == .fullColor {
            LineBadge(line: line, compact: true)
        } else {
            Text(line.name).font(.caption.bold()).fixedSize()
        }
    }
}

/// A line and the minutes until it leaves, for the small places on a watch face.
private struct SmallCountdown: View {
    let line: Line?
    let time: String
    let label: String
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("\(line?.name ?? "") \(time) · \(label)")
        case .accessoryCorner:
            Text(line?.name ?? "").font(.headline).widgetLabel { Text("\(time) · \(label)") }
        default:
            VStack(spacing: 0) {
                Text(line?.name ?? "").font(.caption2.bold()).foregroundStyle(LineColors.background(for: line)).widgetAccentable()
                Text(time).font(.headline).monospacedDigit().minimumScaleFactor(0.5)
            }
        }
    }
}

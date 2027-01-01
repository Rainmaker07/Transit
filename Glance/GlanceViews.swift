import SwiftUI
import TransitKit
import WidgetKit

/// The widget views, shared with the app so Settings can show what they look like.
struct DeparturesWidgetView: View {
    let stopName: String
    let departures: [Departure]
    let now: Date
    var failed = false
    var note: String?
    /// Set by the app's preview; widgets read the family from the environment.
    var family: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily

    private var size: WidgetFamily { family ?? environmentFamily }

    private var rows: Int {
        switch size {
        case .systemSmall: return 3
        case .systemMedium: return 4
        case .systemLarge: return 7
        case .accessoryRectangular: return 2
        default: return 3
        }
    }

    var body: some View {
        if size == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                Text(stopName).font(.caption2.bold()).fixedSize(horizontal: false, vertical: true)
                ForEach(departures.prefix(rows)) { departure in
                    HStack(spacing: 4) {
                        Text(departure.line?.name ?? "").bold()
                        Text(ShortName.direction(departure.direction ?? "")).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 2)
                        Text(Format.relative(departure.bestTime, now: now)).monospacedDigit()
                    }
                    .font(.caption)
                }
            }
        } else {
            // As many rows as fit with room to breathe: a long name takes two lines.
            ViewThatFits(in: .vertical) {
                list(rows)
                list(rows - 1)
                list(rows - 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func list(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: size == .systemSmall ? 6 : 8) {
            HStack {
                Image(systemName: "clock.fill").foregroundStyle(.blue)
                Text(stopName).font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
            }
            if failed && departures.isEmpty {
                Text(note ?? "Couldn't load departures.").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if departures.isEmpty {
                Text("Nothing leaves in the next hour.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(departures.prefix(count)) { departure in
                HStack(spacing: 6) {
                    LineBadge(line: departure.line, compact: true)
                    if size != .systemSmall {
                        Text(ShortName.direction(departure.direction ?? "")).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .strikethrough(departure.cancelled)
                    }
                    Spacer(minLength: 2)
                    if departure.cancelled {
                        Text("Cancelled").font(.caption.bold()).foregroundStyle(.red)
                    } else {
                        Text(Format.relative(departure.bestTime, now: now))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                        DelayText(seconds: departure.delay)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ConnectionWidgetView: View {
    let from: String
    let to: String
    let journeys: [Journey]
    let now: Date
    var failed = false
    var family: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily

    private var size: WidgetFamily { family ?? environmentFamily }

    private static func isCancelled(_ journey: Journey) -> Bool { journey.legs.contains(where: \.cancelled) }

    /// In time order, with at most one cancelled one, so cancellations don't take all the room.
    private func rows(_ count: Int) -> [Journey] {
        var cancelled = 0
        return Array(journeys.filter { journey in
            guard Self.isCancelled(journey) else { return true }
            cancelled += 1
            return cancelled == 1
        }.prefix(count))
    }

    var body: some View {
        if size == .accessoryRectangular {
            VStack(alignment: .leading, spacing: 1) {
                Text("To \(to)").font(.caption2.bold()).fixedSize(horizontal: false, vertical: true)
                // No room for cancelled ones on the lock screen: only what runs.
                ForEach(journeys.filter { !Self.isCancelled($0) }.prefix(2)) { journey in
                    HStack(spacing: 4) {
                        Text(Format.relative(journey.departure, now: now)).bold().monospacedDigit()
                        Text(journey.transitLegs.compactMap { $0.line?.name }.joined(separator: " › ")).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(from).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text("→ \(to)").font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
                }
                if journeys.isEmpty {
                    Text(failed ? "Couldn't load connections." : "No connection found.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(rows(size == .systemSmall ? 2 : 3)) { journey in
                    HStack(spacing: 6) {
                        Text(Self.isCancelled(journey) ? "✕" : Format.relative(journey.departure, now: now))
                            .font(.headline)
                            .foregroundStyle(Self.isCancelled(journey) ? Color.red : Color.primary)
                            .accessibilityLabel(Self.isCancelled(journey) ? "Cancelled" : Format.relative(journey.departure, now: now))
                            .monospacedDigit()
                            .frame(minWidth: 44, alignment: .leading)
                        HStack(spacing: 3) {
                            ForEach(Array(journey.transitLegs.prefix(size == .systemSmall ? 2 : 4).enumerated()), id: \.offset) { _, leg in
                                LineBadge(line: leg.line, compact: true)
                            }
                        }
                        Spacer(minLength: 2)
                        if Self.isCancelled(journey) {
                            if size != .systemSmall { Text("Cancelled").font(.caption.bold()).foregroundStyle(.red) }
                        } else if size != .systemSmall {
                            Text("arr. \(Format.time(journey.arrival))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Sample data for widget placeholders and the app's preview.
enum GlanceSamples {
    static func departures(now: Date = .now) -> [Departure] {
        let items: [(String, Product, String, Int)] = [
            ("U8", .subway, "Wittenau", 1), ("S5", .suburban, "Strausberg Nord", 3),
            ("M48", .bus, "Busseallee", 4), ("U2", .subway, "Pankow", 6),
            ("RE1", .regional, "Frankfurt (Oder)", 9), ("M4", .tram, "Hackescher Markt", 11),
        ]
        return items.enumerated().map { index, item in
            Departure(tripId: "sample-\(index)", when: now.addingTimeInterval(Double(item.3 * 60) + 20),
                      direction: item.2, line: Line(name: item.0, product: item.1))
        }
    }

    static func journeys(now: Date = .now) -> [Journey] {
        let a = Place(kind: .stop, id: "a", name: "U Hermannplatz")
        let b = Place(kind: .stop, id: "b", name: "S+U Alexanderplatz")
        return [4, 9, 14].map { minutes in
            let start = now.addingTimeInterval(Double(minutes * 60) + 20)
            return Journey(legs: [Leg(origin: a, destination: b, departure: start, arrival: start.addingTimeInterval(11 * 60),
                                      line: Line(name: "U8", product: .subway), direction: "Wittenau")])
        }
    }

    static func trip(now: Date = .now) -> TripActivityAttributes.ContentState {
        let first = now.addingTimeInterval(-3 * 60)
        return TripActivityAttributes.ContentState(
            rides: [
                .init(line: "U8", product: "subway", direction: "Wittenau", from: "U Hermannplatz", to: "S+U Alexanderplatz",
                      departure: first, arrival: first.addingTimeInterval(11 * 60), platform: "1",
                      hint: "Board at the front", exit: "Alexanderstraße"),
                .init(line: "S5", product: "suburban", direction: "Strausberg Nord", from: "S+U Alexanderplatz", to: "S Ostkreuz",
                      departure: first.addingTimeInterval(14 * 60), arrival: first.addingTimeInterval(21 * 60), platform: "2",
                      hint: "Board in the middle"),
            ],
            leaveAt: first.addingTimeInterval(-5 * 60), arrival: first.addingTimeInterval(21 * 60),
            delayMinutes: 2, updated: now
        )
    }
}

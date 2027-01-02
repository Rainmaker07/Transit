import SwiftUI
import TransitKit

/// A leg drawn as a line diagram: stops as rings on a coloured bar, walks as dotted lines.
struct LegTimelineView<Extra: View>: View {
    let leg: Leg
    let showOrigin: Bool
    let isLast: Bool
    var service: LegService?
    var tightChange: TightChange?
    /// "I walked this" only appears once the trip is marked as taken.
    var canTimeWalk = false
    /// For a bus or tram: the stopping point it leaves from, when the stop has several.
    var stopPoint: StopPointAdvice?
    /// Which side of the road the bus or tram leaves from, for the road-side setting.
    var stopSide: RoadSide?
    /// For a bus or tram after another ride: how to get to its stopping point.
    var stopChange: StopChange?
    /// The platform that change starts from, so a missing exit can be added.
    var changePlatform: PlatformExitInfo?
    /// For a walk: opens it on the map.
    var showOnMap: (() -> Void)?
    @State private var addingExit = false
    @ViewBuilder var extra: () -> Extra
    @Environment(WalkingStore.self) private var walking
    @Environment(AppRouter.self) private var router
    @State private var timing = false
    @AppStorage("describeRoadSide") private var describeRoadSide = false
    @AppStorage(TimeStyle.key) private var scheduledTimes = true
    @Environment(WeatherStore.self) private var weather
    @State private var rain: WalkRain?
    @State private var ground: GroundAdvice?

    /// The timetable's time, or the live one when the switch for live times is on.
    private func shown(_ scheduled: Date?, _ live: Date?) -> Date? {
        scheduledTimes ? (scheduled ?? live) : (live ?? scheduled)
    }

    private var color: Color { leg.walking ? Color.gray.opacity(0.5) : LineColors.background(for: leg.line) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showOrigin {
                stopRow(time: shown(leg.plannedDeparture, leg.departure), delay: leg.walking ? nil : leg.departureDelay, name: leg.origin.name, place: leg.origin,
                        platform: leg.departurePlatform, bold: !leg.walking)
            }
            HStack(alignment: .top, spacing: 8) {
                Color.clear.frame(width: 52)
                bar.frame(width: 18)
                VStack(alignment: .leading, spacing: 8) {
                    if leg.walking {
                        HStack(spacing: 8) {
                            Text(walkText).font(.caption).foregroundStyle(.secondary)
                            if canTimeWalk, let distance = leg.distance, distance > 0 {
                                Button("I walked this") { timing = true }
                                    .font(.caption)
                                    .accessibilityIdentifier("timeWalkButton")
                            }
                            if let showOnMap, let distance = leg.distance, distance > 0 {
                                Button("Map", action: showOnMap)
                                    .font(.caption.weight(.semibold))
                                    .accessibilityIdentifier("walkOnMap")
                            }
                        }
                        .sheet(isPresented: $timing) { WalkCalibrationView(distance: leg.distance) }
                        .task(id: leg.departure) { rain = await weather.walkOutlook(for: leg) }
                        .task(id: leg.departure) {
                            guard leg.walking, let start = leg.departure ?? leg.plannedDeparture,
                                  let end = leg.arrival ?? leg.plannedArrival, end > .now,
                                  let place = leg.origin.coordinate else { ground = nil; return }
                            ground = await weather.groundAdvice(near: place, at: start)
                        }
                        if hasWalk, let message = ground?.message ?? ground?.warning {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(message, systemImage: "snowflake")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.cyan)
                                if let warning = ground?.warning, warning != message {
                                    Text("German Weather Service: \(warning)").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("walkGround")
                        }
                        if hasWalk, let message = rain?.message {
                            Label(message, systemImage: "cloud.rain.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.blue)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("walkRain")
                        }
                    } else {
                        HStack(spacing: 6) {
                            LineBadge(line: leg.line, compact: true)
                            Text("to \(leg.direction ?? leg.destination.name)").font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            if leg.cancelled { Text("Cancelled").font(.caption.bold()).foregroundStyle(.red) }
                        }
                        if let stopChange {
                            StopChangeCard(change: stopChange, speed: walking.speed,
                                           addExit: changePlatform == nil ? nil : { addingExit = true })
                                .sheet(isPresented: $addingExit) {
                                    if let changePlatform {
                                        NavigationStack { ExitEditorView(prefill: nil, editing: changePlatform) }
                                    }
                                }
                        } else if stopPoint?.position.label != nil || (describeRoadSide && stopSide != nil) {
                            StopPointLabel(advice: stopPoint, line: leg.line?.name ?? "",
                                           side: describeRoadSide ? stopSide : nil)
                        }
                        if let occupancy = leg.occupancy {
                            OccupancyIcon(occupancy: occupancy, showsLabel: true)
                                .accessibilityIdentifier("legOccupancy")
                        }
                        DisruptionNote(disruptions: leg.disruptions)
                        if let tightChange {
                            Label("Tight change: about \(Int((tightChange.needed / 60).rounded(.up))) min at your pace, \(max(0, Int(tightChange.available / 60))) min in the timetable",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("tightChange")
                        }
                        if let service, !service.isEmpty {
                            ServiceLine(service: service)
                        }
                        if let stopovers = leg.stopovers, stopovers.count > 2 {
                            // Counted the German way: every stop after boarding, the destination included.
                            let stops = stopovers.count - 1
                            DisclosureGroup("\(stops) \(stops == 1 ? "stop" : "stops") · \(Format.duration(rideTime))") {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(Array(stopovers.dropFirst().dropLast().enumerated()), id: \.offset) { _, stopover in
                                        StopoverRow(stopover: stopover, product: leg.line?.product)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                                .accessibilityIdentifier("stopoverList")
                            }
                            .font(.caption)
                        } else if let stopovers = leg.stopovers, stopovers.count == 2 {
                            Text("1 stop · \(Format.duration(rideTime))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        extra()
                    }
                }
                .padding(.vertical, 8)
            }
            if isLast {
                stopRow(time: shown(leg.plannedArrival, leg.arrival), delay: leg.walking ? nil : leg.arrivalDelay, name: leg.destination.name, place: leg.destination,
                        platform: leg.arrivalPlatform, bold: true, final: true)
            } else if !leg.walking {
                stopRow(time: shown(leg.plannedArrival, leg.arrival), delay: leg.arrivalDelay, name: leg.destination.name, place: leg.destination,
                        platform: leg.arrivalPlatform, bold: true)
            }
        }
    }

    private var rideTime: TimeInterval? {
        guard let start = leg.departure, let end = leg.arrival else { return nil }
        return end.timeIntervalSince(start)
    }

    /// Whether there is anywhere to go: a change on the spot has no walk to warn about.
    private var hasWalk: Bool { (leg.distance ?? 0) > 0 || (rideTime ?? 60) >= 60 }

    private var walkText: String {
        let minutes = rideTime.flatMap { $0 >= 60 ? " · \(Int($0 / 60)) min" : nil } ?? ""
        // A walk is timed at the user's own speed, not the timetable's.
        if let distance = leg.distance, distance > 0 {
            let minutes = walking.minutes(forMeters: distance)
            var text = "Walk \(distance) m · \(minutes) min"
            if let extra = ground?.extra(forWalkOf: minutes) { text += " · +\(extra.minutes) min for \(extra.reason)" }
            return text
        }
        return "Change\(minutes)"
    }

    @ViewBuilder private var bar: some View {
        if leg.walking {
            Rectangle()
                .fill(.clear)
                .overlay(VerticalLine().stroke(Color.gray.opacity(0.6), style: StrokeStyle(lineWidth: 3, dash: [1, 6], dashPhase: 0)).frame(width: 3))
                .frame(minHeight: 24)
        } else {
            HStack { Spacer(); color.frame(width: 6); Spacer() }
        }
    }

    /// A stop opens its board, on the tab for the ride it belongs to: the train, not the bus at the same station.
    @ViewBuilder private func stopName(_ name: String, place: Place, bold: Bool) -> some View {
        let text = Text(name).font(.subheadline.weight(bold ? .bold : .regular))
        if place.isStop {
            Button {
                router.openBoard(place, kind: BoardKind(product: leg.walking ? nil : leg.line?.product))
            } label: {
                (text + Text(" ") + Text(Image(systemName: "chevron.right")).font(.caption2).foregroundColor(.secondary))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the departures here")
        } else {
            text.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stopRow(time: Date?, delay: Int?, name: String, place: Place, platform: String?, bold: Bool, final: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Format.time(time))
                .font(.subheadline.weight(bold ? .bold : .regular))
                .monospacedDigit()
                .fixedSize()
                .frame(width: 52, alignment: .leading)
            ZStack {
                if final {
                    Image(systemName: "mappin.circle.fill").foregroundStyle(.red)
                } else {
                    Circle().fill(.white).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(color, lineWidth: 4))
                }
            }
            .frame(width: 18)
            stopName(name, place: place, bold: bold)
            DelayText(seconds: delay, showsOnTime: true)
            Spacer()
            if let platform {
                Text("Pl. \(platform)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Between two parts of a trip with stops: where to get out, and how long there is.
struct StayRow: View {
    let stay: Stay
    let before: Leg?
    let after: Leg

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "mappin.and.ellipse").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Your stop: \(stay.place.name)").font(.subheadline.weight(.bold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stayRow")
    }

    private var detail: String {
        guard let arrives = before?.arrival ?? before?.plannedArrival, let leaves = after.departure ?? after.plannedDeparture else {
            return "You planned \(stay.minutes) min here."
        }
        let time = Int(leaves.timeIntervalSince(arrives) / 60)
        if time < stay.minutes { return "Only \(max(0, time)) min left of the \(stay.minutes) you planned: go on at \(Format.time(leaves))." }
        return "\(time) min here, go on at \(Format.time(leaves))."
    }
}

/// "every 10 min · next 14:32 +2" under a ride.
struct ServiceLine: View {
    let service: LegService

    var body: some View {
        HStack(spacing: 6) {
            if let frequency = service.frequencyText {
                Label(frequency, systemImage: "arrow.triangle.2.circlepath")
            }
            if service.frequencyText != nil, service.next != nil {
                Text("·")
            }
            if let next = service.next {
                Text("next \(Format.time(next.bestTime))")
                    .monospacedDigit()
                DelayText(seconds: next.delay)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("legService")
    }
}

/// A vertical line shape for dotted walking segments.
private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }
}

/// One stop on the way: the timetable time in a fixed column, the live delay next to it, then the name.
struct StopoverRow: View {
    let stopover: Stopover
    var product: Product?
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Format.time(stopover.plannedTime))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .strikethrough(stopover.cancelled)
                .fixedSize()
                .frame(width: 46, alignment: .leading)
            Group {
                if stopover.cancelled {
                    Image(systemName: "xmark").foregroundStyle(.red)
                } else if let delay = stopover.delay {
                    let minutes = delay / 60
                    Text(minutes == 0 ? "+0" : minutes > 0 ? "+\(minutes)" : "\(minutes)")
                        .foregroundStyle(minutes >= 1 ? Color.red : Color.green)
                        .bold()
                        .monospacedDigit()
                }
            }
            .fixedSize()
            .frame(width: 30, alignment: .leading)
            Button {
                router.openBoard(stopover.stop, kind: BoardKind(product: product))
            } label: {
                Text(stopover.stop.name)
                    .strikethrough(stopover.cancelled)
                    .foregroundStyle(stopover.cancelled ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!stopover.stop.isStop)
            .accessibilityHint("Shows the departures here")
            if let occupancy = Occupancy(loadFactor: stopover.loadFactor) {
                OccupancyIcon(occupancy: occupancy)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

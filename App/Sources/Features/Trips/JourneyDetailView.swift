import MapKit
import SwiftUI
import TransitKit

struct JourneyDetailView: View {
    let journey: Journey
    @Environment(ExitStore.self) private var exitStore

    var body: some View {
        let advice = BoardingAdvisor.advice(for: journey, database: exitStore.database)
        List {
            Section {
                JourneyMap(legs: journey.legs)
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                HStack {
                    Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))").font(.headline)
                    Spacer()
                    Text(Format.duration(journey.duration)).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                Section {
                    LegView(leg: leg)
                    if let legAdvice = advice[index] {
                        BoardingAdviceView(advice: legAdvice, arrivalStation: leg.destination.name)
                    } else if leg.isTransit, leg.line?.product?.hasPlatformPositions == true {
                        NavigationLink {
                            ExitEditorView(prefill: ExitEditorView.Prefill(leg: leg))
                        } label: {
                            Label("No exit data for \(leg.destination.name). Add it", systemImage: "plus.circle")
                                .font(.footnote)
                        }
                    }
                }
            }
        }
        .navigationTitle("Trip")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LegView: View {
    let leg: Leg

    var body: some View {
        if leg.walking {
            Label {
                VStack(alignment: .leading) {
                    Text(walkTitle)
                    Text("\(Format.time(leg.departure)) – \(Format.time(leg.arrival))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "figure.walk")
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    LineBadge(line: leg.line)
                    Text(leg.direction ?? "").font(.subheadline).lineLimit(1)
                    Spacer()
                    if leg.cancelled {
                        Text("Cancelled").font(.caption.bold()).foregroundStyle(.red)
                    }
                }
                stopLine(time: leg.departure, delay: leg.departureDelay, name: leg.origin.name, platform: leg.departurePlatform)
                if let stopovers = leg.stopovers, stopovers.count > 2 {
                    DisclosureGroup("\(stopovers.count - 2) stops") {
                        ForEach(Array(stopovers.dropFirst().dropLast().enumerated()), id: \.offset) { _, stopover in
                            HStack {
                                Text(Format.time(stopover.bestTime)).monospacedDigit().foregroundStyle(.secondary)
                                Text(stopover.stop.name)
                            }
                            .font(.caption)
                        }
                    }
                    .font(.caption)
                }
                stopLine(time: leg.arrival, delay: leg.arrivalDelay, name: leg.destination.name, platform: leg.arrivalPlatform)
            }
        }
    }

    private var walkTitle: String {
        if let distance = leg.distance, distance > 0 {
            return "Walk \(distance) m to \(leg.destination.name)"
        }
        return "Change at \(leg.destination.name)"
    }

    private func stopLine(time: Date?, delay: Int?, name: String, platform: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(Format.time(time)).monospacedDigit().bold()
            DelayText(seconds: delay)
            Text(name)
            Spacer()
            if let platform {
                Text("Pl. \(platform)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct JourneyMap: View {
    let legs: [Leg]

    var body: some View {
        Map(initialPosition: .automatic) {
            ForEach(Array(legs.enumerated()), id: \.offset) { _, leg in
                let points = route(for: leg)
                if points.count > 1 {
                    if leg.walking {
                        MapPolyline(coordinates: points)
                            .stroke(.gray, style: StrokeStyle(lineWidth: 3, dash: [4, 4]))
                    } else {
                        MapPolyline(coordinates: points)
                            .stroke(LineColors.background(for: leg.line), lineWidth: 5)
                    }
                }
            }
            if let start = legs.first?.origin.coordinate {
                Marker(legs.first?.origin.name ?? "", systemImage: "circle.fill", coordinate: start.cl)
                    .tint(.green)
            }
            if let end = legs.last?.destination.coordinate {
                Marker(legs.last?.destination.name ?? "", systemImage: "flag.fill", coordinate: end.cl)
                    .tint(.red)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
    }

    private func route(for leg: Leg) -> [CLLocationCoordinate2D] {
        if let polyline = leg.polyline, polyline.count > 1 { return polyline.map(\.cl) }
        if let stopovers = leg.stopovers {
            let points = stopovers.compactMap(\.stop.coordinate).map(\.cl)
            if points.count > 1 { return points }
        }
        return [leg.origin.coordinate, leg.destination.coordinate].compactMap { $0?.cl }
    }
}

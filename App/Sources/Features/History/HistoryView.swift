import SwiftUI
import UniformTypeIdentifiers
import TransitKit

/// The connections the user checked off, with statistics: how often, which modes, which lines.
struct NetworkHeatTarget: Hashable {}
struct RecapTarget: Hashable {}

struct HistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TakenTripStore.self) private var store
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.trips.isEmpty {
                    ContentUnavailableView {
                        Label("No trips yet", systemImage: "checkmark.circle")
                    } description: {
                        Text("Open a connection and tap \"I took this\" to keep it here.")
                    }
                } else {
                    content(stats: store.stats)
                }
            }
            .navigationTitle("Your trips")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                TakenTripDetailView(tripId: id)
            }
            .navigationDestination(for: ProgressTarget.self) { target in
                ProgressListView(target: target)
            }
            .navigationDestination(for: DisruptionTarget.self) { _ in DisruptionLogView() }
            .navigationDestination(for: DelayTarget.self) { target in
                DelayHistoryView(line: target.line)
            }
            .navigationDestination(for: RecapTarget.self) { _ in RecapView() }
            .navigationDestination(for: NetworkHeatTarget.self) { _ in
                NetworkHeatView().navigationTitle("Your network").navigationBarTitleDisplayMode(.inline)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if !store.trips.isEmpty {
                        Menu {
                            ShareLink(item: HistoryFile(trips: store.trips, format: .csv),
                                      preview: SharePreview("Flink trips (spreadsheet)")) {
                                Label("Spreadsheet (CSV)", systemImage: "tablecells")
                            }
                            ShareLink(item: HistoryFile(trips: store.trips, format: .json),
                                      preview: SharePreview("Flink trips (JSON)")) {
                                Label("Data (JSON)", systemImage: "curlybraces")
                            }
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("exportHistory")
                    }
                }
            }
        }
        // The sheet opens straight away; what takes longer to work out follows.
        .task(id: store.trips.isEmpty ? -1 : store.revision) { await store.prepareHistory() }
    }

    private func content(stats: TripStats) -> some View {
        List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(value: "\(stats.trips)", label: stats.trips == 1 ? "trip" : "trips", icon: "checkmark.circle.fill", tint: .green)
                    StatTile(value: "\(stats.rides)", label: stats.rides == 1 ? "ride" : "rides", icon: "tram.fill", tint: .blue)
                    StatTile(value: hours(stats.timeOnBoard), label: "on board", icon: "clock.fill", tint: .orange)
                    StatTile(value: "\(stats.tripsThisMonth)", label: "this month", icon: "calendar", tint: .purple)
                    let carbon = store.carbon
                    StatTile(value: kilometres(carbon.kilometres), label: "by public transport", icon: "point.topleft.down.to.point.bottomright.curvepath.fill", tint: .teal)
                    StatTile(value: kilograms(carbon.savedKg), label: "CO₂ saved against driving", icon: "leaf.fill", tint: .green)
                        .accessibilityIdentifier("co2Saved")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .accessibilityIdentifier("historyStats")

            Section {
                Button { path.append(RecapTarget()) } label: {
                    Label("Your week, month and year", systemImage: "sparkles.rectangle.stack.fill")
                }
                .accessibilityIdentifier("recapButton")
            } header: {
                Text("Recap")
            }

            Section {
                Group {
                    if let network = store.network {
                        ProgressSection(progress: network.progress) { target in
                            path.append(target)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Your network")
            } footer: {
                Text("Tap a tile for the full list with what you have been on ticked off. A station counts once per trip.")
            }
            .accessibilityIdentifier("networkProgress")

            Section {
                Button { path.append(NetworkHeatTarget()) } label: {
                    NetworkHeatView(preview: true)
                        .frame(height: 190)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(alignment: .bottomTrailing) {
                            Label("Open", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.bold()).padding(6).background(.ultraThinMaterial, in: Capsule()).padding(8)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Where you have been")
            } footer: {
                Text("The stretches you rode are in colour, thicker the more often. Grey lines are still to ride. Rides recorded before this version follow the line between your stations.")
            }

            if !stats.modes.isEmpty {
                Section("Modes") {
                    let most = stats.modes.first?.count ?? 1
                    ForEach(stats.modes, id: \.key) { mode in
                        ModeBar(product: mode.key, count: mode.count, fraction: Double(mode.count) / Double(most))
                    }
                }

                Section("Most used") {
                    ForEach(stats.modes, id: \.key) { mode in
                        if let top = stats.topLine(of: mode.key) {
                            HStack {
                                Text(mode.key.displayName)
                                Spacer()
                                LineBadge(line: Line(name: top.key.name, product: top.key.product), compact: true)
                                Text(times(top.count)).font(.caption).foregroundStyle(.secondary).frame(minWidth: 44, alignment: .trailing)
                            }
                        }
                    }
                }
            }

            let usual = store.usual
            if !usual.isEmpty {
                Section {
                    ForEach(usual.prefix(5)) { trip in
                        HStack(spacing: 10) {
                            LineBadge(line: Line(name: trip.lineName, product: trip.product), compact: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(trip.origin) → \(trip.destination)").font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(TripHistory.dayPattern(trip.weekdays, calendar: .current)) at \(trip.time)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(times(trip.count)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Your usual trips")
                } footer: {
                    Text("Today shows the next one with its live delay, around its usual time.")
                }
                .accessibilityIdentifier("usualTrips")
            }

            let reliability = store.reliability
            if !reliability.isEmpty || !store.delayRecords.isEmpty {
                Section {
                    NavigationLink(value: DelayTarget(line: nil)) {
                        Label("Delay history", systemImage: "chart.bar.xaxis")
                    }
                    .accessibilityIdentifier("delayHistoryLink")
                    ForEach(reliability) { line in
                        NavigationLink(value: DelayTarget(line: line.lineName)) {
                        HStack(spacing: 10) {
                            LineBadge(line: Line(name: line.lineName, product: line.product), compact: true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(line.summary).font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                                GeometryReader { geometry in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.secondary.opacity(0.2))
                                        Capsule().fill(reliabilityColor(line.onTimeShare))
                                            .frame(width: max(6, geometry.size.width * line.onTimeShare))
                                    }
                                }
                                .frame(height: 6)
                            }
                            Text("\(line.rides) rides").font(.caption).foregroundStyle(.secondary).fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Text("Reliability on your trips")
                } footer: {
                    Text("From the delays of the rides you took. A ride counts as late from 3 minutes. Delays are kept from when you tick a trip and while Flink follows it.")
                }
                .accessibilityIdentifier("reliability")
            }

            if !store.disruptionRecords.isEmpty {
                Section {
                    NavigationLink(value: DisruptionTarget()) {
                        LabeledContent {
                            Text("\(store.disruptionRecords.count)")
                        } label: {
                            Label("Cancellations & early ends", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        }
                    }
                    .accessibilityIdentifier("disruptionLogLink")
                } footer: {
                    Text("Rides that ended early and departures that were cancelled while you waited.")
                }
            }

            Section {
                ConnectionHeat(routes: stats.routes)
            } header: {
                Text("Top connections")
            }

            Section("Top lines") {
                ForEach(stats.lines.prefix(5), id: \.key) { line in
                    HStack {
                        LineBadge(line: Line(name: line.key.name, product: line.key.product), compact: true)
                        Text(line.key.product?.displayName ?? "").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Text(times(line.count)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Top stations") {
                ForEach(stats.stations.prefix(5), id: \.key) { station in
                    HStack {
                        Text(station.key).font(.subheadline)
                        Spacer()
                        Text(times(station.count)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(months) { month in
                Section(month.title) {
                    ForEach(month.trips) { trip in
                        NavigationLink(value: trip.id) {
                            TakenTripRow(trip: trip)
                        }
                        .accessibilityIdentifier("takenTripRow")
                        .swipeActions {
                            Button(role: .destructive) { store.delete(trip) } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("historyList")
    }

    private struct Month: Identifiable {
        var title: String
        var trips: [TakenTrip]
        var id: String { title }
    }

    private var months: [Month] { store.remembered("months", Self.months) }

    private static func months(of trips: [TakenTrip]) -> [Month] {
        var result: [Month] = []
        // The trips are sorted by date, so those of a month follow each other.
        for trip in trips {
            if let last = result.last?.trips.last,
               Calendar.current.isDate(last.departure, equalTo: trip.departure, toGranularity: .month) {
                result[result.count - 1].trips.append(trip)
            } else {
                result.append(Month(title: trip.departure.formatted(.dateTime.month(.wide).year()), trips: [trip]))
            }
        }
        return result
    }

    private func reliabilityColor(_ share: Double) -> Color {
        share >= 0.9 ? .green : share >= 0.7 ? .orange : .red
    }

    private func kilometres(_ km: Double) -> String {
        km < 10 ? String(format: "%.1f km", km) : "\(Int(km.rounded())) km"
    }

    private func kilograms(_ kg: Double) -> String {
        kg < 1 ? "\(Int((kg * 1000).rounded())) g" : kg < 10 ? String(format: "%.1f kg", kg) : "\(Int(kg.rounded())) kg"
    }

    private func times(_ count: Int) -> String { count == 1 ? "1×" : "\(count)×" }

    private func hours(_ interval: TimeInterval) -> String {
        let minutes = Int((interval / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : String(format: "%.1f h", Double(minutes) / 60)
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(value).font(.title2.weight(.heavy)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassPanel(cornerRadius: 18)
    }
}

private struct ModeBar: View {
    let product: Product
    let count: Int
    let fraction: Double

    var body: some View {
        HStack(spacing: 10) {
            Text(product.displayName).font(.subheadline).fixedSize().frame(minWidth: 96, alignment: .leading)
            GeometryReader { geometry in
                Capsule()
                    .fill(LineColors.background(for: product))
                    .frame(width: max(8, geometry.size.width * fraction))
            }
            .frame(height: 12)
            Text("\(count)").font(.caption.bold()).monospacedDigit().frame(minWidth: 24, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TakenTripRow: View {
    let trip: TakenTrip

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                ForEach(Array(trip.rides.enumerated()), id: \.offset) { _, ride in
                    LineBadge(line: Line(name: ride.lineName ?? "?", product: ride.product), compact: true)
                }
                Spacer()
                Text(trip.departure.formatted(.dateTime.weekday(.abbreviated).day().hour().minute()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(trip.routeName).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}

/// The history as a file to share: a spreadsheet or the full data.
struct HistoryFile: Transferable {
    enum Kind { case csv, json }
    let trips: [TakenTrip]
    let format: Kind

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { file in
            Data(HistoryExport.csv(file.trips).utf8)
        }
        .exportingCondition { $0.format == .csv }
        .suggestedFileName("Flink trips.csv")
        DataRepresentation(exportedContentType: .json) { file in
            HistoryExport.json(file.trips)
        }
        .exportingCondition { $0.format == .json }
        .suggestedFileName("Flink trips.json")
    }
}

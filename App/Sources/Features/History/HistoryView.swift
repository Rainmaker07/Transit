import SwiftUI
import TransitKit

/// The connections the user checked off, with statistics: how often, which modes, which lines.
struct HistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TakenTripStore.self) private var store

    var body: some View {
        NavigationStack {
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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func content(stats: TripStats) -> some View {
        List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    StatTile(value: "\(stats.trips)", label: stats.trips == 1 ? "trip" : "trips", icon: "checkmark.circle.fill", tint: .green)
                    StatTile(value: "\(stats.rides)", label: stats.rides == 1 ? "ride" : "rides", icon: "tram.fill", tint: .blue)
                    StatTile(value: hours(stats.timeOnBoard), label: "on board", icon: "clock.fill", tint: .orange)
                    StatTile(value: "\(stats.tripsThisMonth)", label: "this month", icon: "calendar", tint: .purple)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .accessibilityIdentifier("historyStats")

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

            Section("Top connections") {
                ForEach(stats.routes.prefix(5), id: \.key) { route in
                    HStack {
                        Text(route.key).font(.subheadline)
                        Spacer()
                        Text(times(route.count)).font(.caption).foregroundStyle(.secondary)
                    }
                }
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

    private var months: [Month] {
        var result: [Month] = []
        for trip in store.trips {
            let title = trip.departure.formatted(.dateTime.month(.wide).year())
            if let index = result.firstIndex(where: { $0.title == title }) {
                result[index].trips.append(trip)
            } else {
                result.append(Month(title: title, trips: [trip]))
            }
        }
        return result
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

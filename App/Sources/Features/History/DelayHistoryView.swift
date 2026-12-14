import Charts
import SwiftUI
import TransitKit

/// Opens the delay history, for all lines or one.
struct DelayTarget: Hashable {
    var line: String?
}

/// How late the rides you took were: over time, by time of day and weekday, and per line.
struct DelayHistoryView: View {
    @Environment(TakenTripStore.self) private var store
    @State var line: String?

    private var all: [DelayRecord] { store.delayRecords }
    private var records: [DelayRecord] { line.map { name in all.filter { $0.lineName == name } } ?? all }

    var body: some View {
        let records = self.records
        let summary = DelayHistory.summary(records)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                linePicker
                if records.isEmpty {
                    Text("No delays recorded yet. Delays are kept for trips you tick as taken, and updated while Flink follows them.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading).glassPanel()
                } else {
                    summaryCard(summary, records: records)
                    overTime(records)
                    byHour(records)
                    byWeekday(records)
                    if line == nil { perLine }
                    rideList(records)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .background(GlassBackdrop())
        .navigationTitle(line.map { "Delays on \($0)" } ?? "Delay history")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("delayHistory")
    }

    // MARK: Pieces

    private var lines: [(name: String, product: Product?)] {
        var seen = Set<String>()
        return all.compactMap { r in seen.insert(r.lineName).inserted ? (r.lineName, r.product) : nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var linePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(nil, product: nil)
                ForEach(lines, id: \.name) { chip($0.name, product: $0.product) }
            }
            .padding(4)
        }
        .glassCapsule()
        .padding(.top, 6)
    }

    private func chip(_ name: String?, product: Product?) -> some View {
        let selected = line == name
        return Button { withAnimation(.snappy) { line = name } } label: {
            Group {
                if let name {
                    LineBadge(line: Line(name: name, product: product), compact: true)
                } else {
                    Text("All lines").font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(selected ? Color.accentColor.opacity(0.25) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func summaryCard(_ s: DelayHistory.Summary, records: [DelayRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int((s.onTimeShare * 100).rounded()))%").font(.system(size: 40, weight: .heavy)).foregroundStyle(color(share: s.onTimeShare))
                Text("on time").font(.headline).foregroundStyle(.secondary)
                Spacer()
                Text("\(s.rides) rides").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                stat("Average", minutes(s.average))
                stat("Typical", minutes(Double(s.median)))
                stat("Worst", minutes(Double(s.worst)))
                stat("Cancelled", "\(s.cancelled)")
            }
            if let trend = DelayHistory.trend(records), abs(trend) >= 60 {
                Label(trend > 0 ? "Later lately: last 5 rides \(minutes(trend)) later than before"
                                : "Better lately: last 5 rides \(minutes(-trend)) earlier than before",
                      systemImage: trend > 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(trend > 0 ? .orange : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("A ride counts as late from 3 minutes, at arrival.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func overTime(_ records: [DelayRecord]) -> some View {
        card("Over time") {
            Chart(records.prefix(60)) { r in
                BarMark(x: .value("Day", r.date, unit: .day), y: .value("Minutes", r.cancelled ? 0 : Double(r.delay) / 60))
                    .foregroundStyle(r.cancelled ? Color.purple : barColor(r.delay))
                    .position(by: .value("Ride", r.id))
            }
            .chartYAxisLabel("min late")
            .frame(height: 170)
        }
    }

    private func byHour(_ records: [DelayRecord]) -> some View {
        let hours = DelayHistory.byHour(records)
        return card("By time of day") {
            Chart(hours, id: \.hour) { h in
                BarMark(x: .value("Hour", h.hour), y: .value("Minutes", h.average / 60))
                    .foregroundStyle(barColor(Int(h.average)))
            }
            .chartXScale(domain: 0...23)
            .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 23]) { v in AxisValueLabel { Text("\(v.as(Int.self) ?? 0):00") } } }
            .chartYAxisLabel("avg min late")
            .frame(height: 140)
        }
    }

    private func byWeekday(_ records: [DelayRecord]) -> some View {
        let days = DelayHistory.byWeekday(records)
        let symbols = Calendar.current.shortWeekdaySymbols
        return card("By weekday") {
            Chart(days, id: \.weekday) { d in
                BarMark(x: .value("Day", symbols[d.weekday - 1]), y: .value("Minutes", d.average / 60))
                    .foregroundStyle(barColor(Int(d.average)))
            }
            .chartYAxisLabel("avg min late")
            .frame(height: 130)
        }
    }

    private var perLine: some View {
        let grouped = Dictionary(grouping: all, by: \.lineName)
        let rows = grouped.map { (name: $0.key, product: $0.value.first?.product, summary: DelayHistory.summary($0.value)) }
            .sorted { $0.summary.onTimeShare != $1.summary.onTimeShare ? $0.summary.onTimeShare < $1.summary.onTimeShare : $0.name < $1.name }
        return card("By line") {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.name) { index, row in
                    Button { withAnimation(.snappy) { line = row.name } } label: {
                        HStack(spacing: 10) {
                            LineBadge(line: Line(name: row.name, product: row.product), compact: true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(Int((row.summary.onTimeShare * 100).rounded()))% on time · avg \(minutes(row.summary.average)) · worst \(minutes(Double(row.summary.worst)))")
                                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.secondary.opacity(0.2))
                                        Capsule().fill(color(share: row.summary.onTimeShare))
                                            .frame(width: max(6, g.size.width * row.summary.onTimeShare))
                                    }
                                }
                                .frame(height: 5)
                            }
                            Text("\(row.summary.rides)×").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < rows.count - 1 { Divider() }
                }
            }
        }
    }

    private func rideList(_ records: [DelayRecord]) -> some View {
        card("Rides") {
            VStack(spacing: 0) {
                ForEach(Array(records.prefix(100).enumerated()), id: \.element.id) { index, r in
                    HStack(alignment: .top, spacing: 10) {
                        LineBadge(line: Line(name: r.lineName, product: r.product), compact: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(StationName.display(r.origin)) → \(StationName.display(r.destination))")
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Text(r.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        Text(r.cancelled ? "cancelled" : r.delayMinutes <= 0 ? "on time" : "+\(r.delayMinutes) min")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(r.cancelled ? Color.purple : barColor(r.delay))
                    }
                    .padding(.vertical, 8)
                    if index < min(records.count, 100) - 1 { Divider() }
                }
            }
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    // MARK: Formatting

    private func minutes(_ seconds: Double) -> String {
        let m = seconds / 60
        return m < 0.5 ? "0 min" : "\(Int(m.rounded())) min"
    }

    private func barColor(_ seconds: Int) -> Color {
        seconds < 60 ? .green : seconds < LineReliability.lateAfter ? .yellow : seconds < 600 ? .orange : .red
    }

    private func color(share: Double) -> Color {
        share >= 0.9 ? .green : share >= 0.75 ? .orange : .red
    }
}

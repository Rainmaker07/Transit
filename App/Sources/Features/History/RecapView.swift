import SwiftUI
import TransitKit

/// A week, month or year of trips as swipeable cards, in the style of a "wrapped", with a poster
/// at the end that can be shared as a picture.
struct RecapView: View {
    @Environment(TakenTripStore.self) private var store
    @State private var period: Recap.Period = .month
    /// How many periods back from the current one.
    @State private var back = 0
    @State private var page = 0
    @State private var poster: Image?

    private var date: Date {
        Calendar.current.date(byAdding: period.component, value: -back, to: .now) ?? .now
    }

    var body: some View {
        let recap = store.recap(period: period, containing: date)
        let cards = recap.isEmpty ? [] : Self.cards(for: recap, period: period)
        VStack(spacing: 10) {
            Picker("Period", selection: $period) {
                ForEach(Recap.Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .onChange(of: period) { back = 0; page = 0 }
            HStack {
                Button { back += 1; page = 0 } label: { Image(systemName: "chevron.left") }
                    .disabled(!Recap.hasTrips(store.trips, before: recap.interval.start))
                    .accessibilityLabel("Earlier")
                Spacer()
                Text(Self.title(recap, period: period)).font(.headline)
                Spacer()
                Button { back -= 1; page = 0 } label: { Image(systemName: "chevron.right") }
                    .disabled(back == 0)
                    .accessibilityLabel("Later")
            }
            .padding(.horizontal, 24)
            if recap.isEmpty {
                ContentUnavailableView("No trips", systemImage: "calendar",
                                       description: Text("Nothing was ticked off in this \(period.rawValue)."))
            } else {
                TabView(selection: $page) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        RecapCardView(card: card, active: page == index).tag(index)
                    }
                    RecapPosterView(recap: recap, title: Self.title(recap, period: period))
                        .padding(.horizontal, 16).padding(.bottom, 40)
                        .tag(cards.count)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .id("\(period.rawValue)-\(back)")
            }
        }
        .navigationTitle("Recap")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let poster {
                    ShareLink(item: poster, preview: SharePreview("My Flink recap", image: poster)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("shareRecap")
                }
            }
        }
        .task(id: "\(period.rawValue)-\(back)-\(store.revision)") {
            guard !recap.isEmpty else { poster = nil; return }
            let renderer = ImageRenderer(content: RecapPosterView(recap: recap, title: Self.title(recap, period: period))
                .frame(width: 360, height: 520).environment(\.colorScheme, .dark))
            renderer.scale = 3
            poster = renderer.uiImage.map { Image(uiImage: $0) }
        }
        .accessibilityIdentifier("recapView")
    }

    static func title(_ recap: Recap, period: Recap.Period) -> String {
        let f = DateFormatter()
        switch period {
        case .year: f.dateFormat = "yyyy"; return f.string(from: recap.interval.start)
        case .month: f.dateFormat = "LLLL yyyy"; return f.string(from: recap.interval.start)
        case .week:
            f.dateFormat = "d MMM"
            return "\(f.string(from: recap.interval.start)) – \(f.string(from: recap.interval.end.addingTimeInterval(-1)))"
        }
    }

    // MARK: Cards

    static func cards(for r: Recap, period: Recap.Period) -> [RecapCard] {
        var list: [RecapCard] = []
        let unit = period.rawValue
        var detail = "\(r.rides) rides on \(r.activeDays) day\(r.activeDays == 1 ? "" : "s")."
        if r.previousTrips > 0 {
            let diff = r.trips - r.previousTrips
            detail += diff == 0 ? " The same as the \(unit) before." : " That is \(abs(diff)) \(diff > 0 ? "more" : "fewer") than the \(unit) before."
        }
        list.append(RecapCard(icon: "checkmark.circle.fill", headline: "This \(unit) you took", big: "\(r.trips)",
                              unitText: r.trips == 1 ? "trip" : "trips", detail: detail, colors: [.green, .teal]))

        let hours = Int(r.timeOnBoard / 3600), minutes = Int(r.timeOnBoard / 60) % 60
        list.append(RecapCard(icon: "clock.fill", headline: "Time on board",
                              big: hours > 0 ? "\(hours) h \(minutes)" : "\(minutes)", unitText: hours > 0 ? "min" : "minutes",
                              detail: String(format: "%.0f km by public transport", r.kilometres) +
                                (r.walkedKm >= 0.1 ? String(format: ", and %.1f km on foot.", r.walkedKm) : "."),
                              colors: [.orange, .pink]))

        if !r.modes.isEmpty {
            let top = Double(r.modes.first?.count ?? 1)
            list.append(RecapCard(icon: "tram.fill", headline: "How you travelled", big: r.modes.first?.key.displayName ?? "", unitText: "",
                                  detail: "Rides by mode.", colors: [.blue, .indigo],
                                  bars: r.modes.prefix(5).map { RecapBar(label: $0.key.displayName, value: Double($0.count) / top, text: "\($0.count)", highlight: $0.count == r.modes.first?.count) }))
        }
        if let line = r.topLine {
            let top = Double(max(1, line.count))
            list.append(RecapCard(icon: "arrow.triangle.swap", headline: "Your line", big: line.key.name, unitText: "",
                                  detail: "Ridden \(line.count) time\(line.count == 1 ? "" : "s").", colors: [.purple, .blue],
                                  bars: r.topLines.dropFirst().map {
                                      RecapBar(label: $0.key.name, value: Double($0.count) / top, text: "\($0.count)", highlight: false,
                                               line: Line(name: $0.key.name, product: $0.key.product))
                                  },
                                  bigLine: Line(name: line.key.name, product: line.key.product)))
        }
        if let station = r.topStation {
            list.append(RecapCard(icon: "mappin.circle.fill", headline: "Your station", big: station.key, unitText: "",
                                  detail: "In \(station.count) trip\(station.count == 1 ? "" : "s")." +
                                    (r.topRoute.map { $0.count > 1 ? " Most repeated route: \($0.key), \($0.count) times." : "" } ?? ""),
                                  colors: [.indigo, .purple]))
        }
        if let day = r.busiestWeekday, let hour = r.busiestHour {
            let symbols = Calendar.current.shortWeekdaySymbols
            let top = Double(max(1, r.weekdayCounts.max() ?? 1))
            // Monday first.
            let order = [1, 2, 3, 4, 5, 6, 0]
            list.append(RecapCard(icon: "calendar", headline: "Your rhythm", big: "\(Calendar.current.weekdaySymbols[day - 1])s", unitText: "",
                                  detail: "Around \(hour):00 is when you set off most.", colors: [.red, .orange],
                                  bars: order.map { RecapBar(label: symbols[$0], value: Double(r.weekdayCounts[$0]) / top, text: "\(r.weekdayCounts[$0])", highlight: $0 == day - 1) }))
        }
        if r.savedKg >= 0.1 {
            list.append(RecapCard(icon: "leaf.fill", headline: "Compared with driving alone", big: String(format: "%.1f", r.savedKg),
                                  unitText: "kg CO₂ saved", detail: "Over \(String(format: "%.0f", r.kilometres)) km.", colors: [.mint, .green]))
        }
        if !r.newStations.isEmpty {
            let shown = r.newStations.prefix(6).joined(separator: ", ")
            list.append(RecapCard(icon: "sparkles", headline: "New to you", big: "\(r.newStations.count)",
                                  unitText: r.newStations.count == 1 ? "new station" : "new stations",
                                  detail: shown + (r.newStations.count > 6 ? " and more." : "."), colors: [.yellow, .orange]))
        }
        if r.lateMinutes > 0 || r.cancelledRides > 0 {
            var text = r.lateMinutes > 0 ? "Your arrivals were late by \(r.lateMinutes) min in total." : ""
            if r.cancelledRides > 0 { text += " \(r.cancelledRides) ride\(r.cancelledRides == 1 ? " was" : "s were") cancelled." }
            list.append(RecapCard(icon: "exclamationmark.triangle.fill", headline: "The bumpy part",
                                  big: r.lateMinutes > 0 ? "+\(r.lateMinutes)" : "\(r.cancelledRides)",
                                  unitText: r.lateMinutes > 0 ? "min late" : "cancelled", detail: text.trimmingCharacters(in: .whitespaces),
                                  colors: [Color(white: 0.35), .brown]))
        }
        if let longest = r.longestTrip, let duration = longest.duration, duration > 0 {
            list.append(RecapCard(icon: "arrow.left.and.right", headline: "Your longest trip", big: "\(Int(duration / 60))", unitText: "minutes",
                                  detail: longest.routeName, colors: [.cyan, .blue]))
        }
        return list
    }
}

struct RecapBar: Identifiable {
    /// The same at every redraw, so that swiping doesn't build all the cards again.
    var id: String { "\(label)|\(line?.name ?? "")" }
    var label: String
    /// 0...1
    var value: Double
    var text: String
    var highlight: Bool
    /// When set, the line's badge is drawn in place of the label.
    var line: Line?
}

struct RecapCard: Identifiable {
    var id: String { headline }
    var icon: String
    var headline: String
    var big: String
    var unitText: String
    var detail: String
    var colors: [Color]
    var bars: [RecapBar] = []
    /// When set, the line's badge is drawn in place of the big text.
    var bigLine: Line?
}

private struct RecapCardView: View {
    let card: RecapCard
    /// Whether this page is the one showing, so the bars grow when it comes into view.
    let active: Bool
    @State private var grown = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 32).fill(LinearGradient(colors: card.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            // Soft shapes and a large symbol give each card its own look.
            Circle().fill(.white.opacity(0.12)).frame(width: 320).offset(x: 140, y: -120)
            Circle().fill(.black.opacity(0.08)).frame(width: 260).offset(x: -120, y: 380)
            Image(systemName: card.icon)
                .font(.system(size: 170, weight: .bold))
                .foregroundStyle(.white.opacity(0.14))
                .offset(x: 150, y: 60)
                .rotationEffect(.degrees(-8))
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: card.icon).font(.title.weight(.semibold))
                    .padding(12).background(.white.opacity(0.22), in: Circle())
                Spacer(minLength: 0)
                Text(card.headline.uppercased()).font(.footnote.weight(.bold)).tracking(1.2).opacity(0.85)
                if let line = card.bigLine {
                    LineBadge(line: line)
                        .scaleEffect(2.6, anchor: .leading)
                        .padding(.vertical, 22)
                } else {
                    Text(card.big)
                        .font(.system(size: 76, weight: .black, design: .rounded))
                        .minimumScaleFactor(0.45)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !card.unitText.isEmpty {
                    Text(card.unitText).font(.title2.weight(.bold)).opacity(0.95)
                }
                if !card.bars.isEmpty {
                    VStack(spacing: 7) {
                        ForEach(card.bars) { bar in
                            HStack(spacing: 8) {
                                Group {
                                    if let line = bar.line {
                                        LineBadge(line: line, compact: true)
                                    } else {
                                        Text(bar.label).font(.caption.weight(.semibold))
                                    }
                                }
                                .frame(width: 74, alignment: .leading)
                                GeometryReader { geometry in
                                    Capsule().fill(.white.opacity(bar.highlight ? 0.95 : 0.4))
                                        .frame(width: max(6, geometry.size.width * (grown ? bar.value : 0)))
                                }
                                .frame(height: 10)
                                Text(bar.text).font(.caption.bold()).monospacedDigit().frame(minWidth: 22, alignment: .trailing)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                Text(card.detail).font(.body.weight(.medium)).opacity(0.92)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(28)
        }
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 32))
        .shadow(color: card.colors.first?.opacity(0.35) ?? .clear, radius: 18, y: 10)
        .padding(.horizontal, 16)
        .padding(.bottom, 44)
        .onChange(of: active) { _, isActive in
            withAnimation(.easeOut(duration: 0.7)) { grown = isActive }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.7)) { grown = active } }
    }
}

/// All the main numbers on one card, drawn to be shared as a picture.
struct RecapPosterView: View {
    let recap: Recap
    let title: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 32)
                .fill(LinearGradient(colors: [Color(red: 0.07, green: 0.12, blue: 0.3), Color(red: 0.35, green: 0.1, blue: 0.45), Color(red: 0.9, green: 0.35, blue: 0.3)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().fill(.white.opacity(0.08)).frame(width: 300).offset(x: 120, y: -100)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "tram.fill")
                    Text("FLINK").font(.footnote.weight(.black)).tracking(2)
                    Spacer()
                    Text(title).font(.footnote.weight(.semibold)).opacity(0.85)
                }
                Text("My \(recap.period.rawValue) in Berlin").font(.system(size: 30, weight: .black, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                    stat("\(recap.trips)", recap.trips == 1 ? "trip" : "trips")
                    stat("\(Int(recap.timeOnBoard / 3600)) h \(Int(recap.timeOnBoard / 60) % 60) min", "on board")
                    stat(String(format: "%.0f km", recap.kilometres), "by public transport")
                    stat(String(format: "%.1f kg", recap.savedKg), "CO₂ saved")
                }
                Spacer(minLength: 0)
                if !recap.topLines.isEmpty {
                    HStack(alignment: .center, spacing: 8) {
                        Text("Top lines").font(.footnote).opacity(0.8)
                        Spacer()
                        ForEach(recap.topLines.prefix(4), id: \.key) { entry in
                            LineBadge(line: Line(name: entry.key.name, product: entry.key.product), compact: true)
                        }
                    }
                }
                if let station = recap.topStation {
                    row("Top station", station.key)
                }
                if !recap.newStations.isEmpty {
                    row("New stations", "\(recap.newStations.count)")
                }
            }
            .padding(26)
        }
        .foregroundStyle(.white)
        .clipShape(RoundedRectangle(cornerRadius: 32))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 26, weight: .heavy, design: .rounded)).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
            Text(label).font(.caption).opacity(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.footnote).opacity(0.8)
            Spacer()
            Text(value).font(.subheadline.weight(.bold)).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

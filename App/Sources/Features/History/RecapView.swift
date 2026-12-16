import SwiftUI
import TransitKit

/// A week, month or year of trips as swipeable cards, in the style of a "wrapped".
struct RecapView: View {
    @Environment(TakenTripStore.self) private var store
    @State private var period: Recap.Period = .month
    /// How many periods back from the current one.
    @State private var back = 0

    private var date: Date {
        Calendar.current.date(byAdding: period.component, value: -back, to: .now) ?? .now
    }
    private var recap: Recap { Recap(trips: store.trips, period: period, containing: date) }

    var body: some View {
        let recap = recap
        VStack(spacing: 10) {
            Picker("Period", selection: $period) {
                ForEach(Recap.Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .onChange(of: period) { back = 0 }
            HStack {
                Button { back += 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(!Recap.hasTrips(store.trips, before: recap.interval.start))
                    .accessibilityLabel("Earlier")
                Spacer()
                Text(title(recap)).font(.headline)
                Spacer()
                Button { back -= 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(back == 0)
                    .accessibilityLabel("Later")
            }
            .padding(.horizontal, 24)
            if recap.isEmpty {
                ContentUnavailableView("No trips", systemImage: "calendar",
                                       description: Text("Nothing was ticked off in this \(period.rawValue)."))
            } else {
                TabView {
                    ForEach(cards(recap)) { card in RecapCardView(card: card) }
                }
                .tabViewStyle(.page)
                .id("\(period.rawValue)-\(back)")
            }
        }
        .navigationTitle("Recap")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("recapView")
    }

    private func title(_ recap: Recap) -> String {
        let f = DateFormatter()
        switch period {
        case .year: f.dateFormat = "yyyy"; return f.string(from: recap.interval.start)
        case .month: f.dateFormat = "LLLL yyyy"; return f.string(from: recap.interval.start)
        case .week:
            f.dateFormat = "d MMM"
            return "\(f.string(from: recap.interval.start)) – \(f.string(from: recap.interval.end.addingTimeInterval(-1)))"
        }
    }

    private func cards(_ r: Recap) -> [RecapCard] {
        var list: [RecapCard] = []
        let unit = period.rawValue
        var trips = "\(r.trips) trip\(r.trips == 1 ? "" : "s")"
        var detail = "\(r.rides) rides on \(r.activeDays) day\(r.activeDays == 1 ? "" : "s")."
        if r.previousTrips > 0 {
            let diff = r.trips - r.previousTrips
            detail += diff == 0 ? " The same as the \(unit) before." : " That is \(abs(diff)) \(diff > 0 ? "more" : "fewer") than the \(unit) before."
        }
        list.append(RecapCard(icon: "checkmark.circle.fill", headline: "This \(unit) you took", big: trips, detail: detail, colors: [.green, .teal]))
        trips = ""
        let hours = Int(r.timeOnBoard / 3600), minutes = Int(r.timeOnBoard / 60) % 60
        list.append(RecapCard(icon: "clock.fill", headline: "Time on board",
                              big: hours > 0 ? "\(hours) h \(minutes) min" : "\(minutes) min",
                              detail: String(format: "%.0f km by public transport", r.kilometres) +
                                (r.walkedKm >= 0.1 ? String(format: ", and %.1f km on foot.", r.walkedKm) : "."),
                              colors: [.orange, .pink]))
        if r.savedKg >= 0.1 {
            list.append(RecapCard(icon: "leaf.fill", headline: "Compared with driving alone",
                                  big: String(format: "%.1f kg CO₂ saved", r.savedKg), detail: "Over \(String(format: "%.0f", r.kilometres)) km.", colors: [.mint, .green]))
        }
        if let line = r.topLine {
            list.append(RecapCard(icon: "tram.fill", headline: "Your line",
                                  big: line.key.name, detail: "Ridden \(line.count) time\(line.count == 1 ? "" : "s")." +
                                    (r.modes.first.map { " Mostly by \($0.key.displayName.lowercased())." } ?? ""), colors: [.blue, .indigo]))
        }
        if let station = r.topStation {
            list.append(RecapCard(icon: "mappin.circle.fill", headline: "Your station",
                                  big: station.key, detail: "In \(station.count) trip\(station.count == 1 ? "" : "s")." +
                                    (r.topRoute.map { $0.count > 1 ? " Most repeated route: \($0.key) (\($0.count)×)." : "" } ?? ""), colors: [.purple, .blue]))
        }
        if let day = r.busiestWeekday, let hour = r.busiestHour {
            let name = Calendar.current.weekdaySymbols[day - 1]
            list.append(RecapCard(icon: "calendar", headline: "Your rhythm",
                                  big: "\(name)s", detail: "Around \(hour):00 is when you set off most.", colors: [.red, .orange]))
        }
        if !r.newStations.isEmpty {
            let shown = r.newStations.prefix(6).joined(separator: ", ")
            list.append(RecapCard(icon: "sparkles", headline: "New to you",
                                  big: "\(r.newStations.count) new station\(r.newStations.count == 1 ? "" : "s")",
                                  detail: shown + (r.newStations.count > 6 ? " and more." : "."), colors: [.yellow, .orange]))
        }
        if r.lateMinutes > 0 || r.cancelledRides > 0 {
            var text = r.lateMinutes > 0 ? "Your arrivals were late by \(r.lateMinutes) min in total." : ""
            if r.cancelledRides > 0 { text += " \(r.cancelledRides) ride\(r.cancelledRides == 1 ? " was" : "s were") cancelled." }
            list.append(RecapCard(icon: "exclamationmark.triangle.fill", headline: "The bumpy part",
                                  big: r.lateMinutes > 0 ? "+\(r.lateMinutes) min" : "\(r.cancelledRides) cancelled", detail: text, colors: [.gray, .brown]))
        }
        if let longest = r.longestTrip, let duration = longest.duration, duration > 0 {
            list.append(RecapCard(icon: "arrow.left.and.right", headline: "Your longest trip",
                                  big: "\(Int(duration / 60)) min", detail: longest.routeName, colors: [.cyan, .blue]))
        }
        return list
    }
}

struct RecapCard: Identifiable {
    let id = UUID()
    var icon: String
    var headline: String
    var big: String
    var detail: String
    var colors: [Color]
}

private struct RecapCardView: View {
    let card: RecapCard

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Image(systemName: card.icon).font(.system(size: 44)).symbolRenderingMode(.hierarchical)
            Text(card.headline).font(.title3.weight(.medium)).opacity(0.9)
            Text(card.big).font(.system(size: 44, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.5)
            Text(card.detail).font(.body).opacity(0.9)
            Spacer()
            Spacer()
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
        .background(LinearGradient(colors: card.colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 28))
        .padding(.horizontal, 16)
        .padding(.bottom, 40)
    }
}

import SwiftUI
import TransitKit

/// The pages of a recap, each with its own colours.
enum RecapPage: Hashable {
    case map, time, lines, station, rhythm, longest, footprint, poster

    static func pages(for content: TakenTripStore.RecapContent) -> [RecapPage] {
        let r = content.recap
        guard !r.isEmpty else { return [] }
        var pages: [RecapPage] = [.map, .time]
        if r.topLine != nil { pages.append(.lines) }
        if r.topStation != nil { pages.append(.station) }
        if r.peak != nil { pages.append(.rhythm) }
        if let trip = r.longestTrip, (trip.duration ?? 0) >= 60 { pages.append(.longest) }
        if r.hasDelays || r.savedKg >= 0.1 { pages.append(.footprint) }
        pages.append(.poster)
        return pages
    }

    static let night = Color(hex: 0x10131C)

    var background: Color {
        switch self {
        case .map, .footprint, .poster: return Self.night
        case .time: return Color(hex: 0xF3791D)
        case .lines: return Color(hex: 0xF4F1EA)
        case .station: return Color(hex: 0x224F86)
        case .rhythm: return Color(hex: 0x16683D)
        case .longest: return Color(hex: 0xF4C6DF)
        }
    }

    var ink: Color {
        switch self {
        case .map, .station, .poster: return .white
        case .time: return Color(hex: 0x1B0D02)
        case .lines: return Color(hex: 0x14161C)
        case .rhythm: return Color(hex: 0xF0D722)
        case .longest: return Color(hex: 0x2A0B1F)
        case .footprint: return Color(hex: 0xFFB000)
        }
    }

    /// Whether the status bar needs dark writing.
    var isLight: Bool { [.time, .lines, .longest].contains(self) }
}

private extension Recap {
    var hasDelays: Bool { lateMinutes > 0 || cancelledRides > 0 }

    /// "DECEMBER", "2026", "14 – 20 DEC"
    var headline: String {
        period == .month ? interval.start.formatted(.dateTime.month(.wide)).uppercased()
            : RecapView.title(period, of: interval.start).uppercased()
    }

    /// "November", "2025" or "the week before"
    var previousName: String {
        guard let date = Calendar.current.date(byAdding: period.component, value: -1, to: interval.start) else { return "" }
        switch period {
        case .week: return "the week before"
        case .month: return date.formatted(.dateTime.month(.wide))
        case .year: return date.formatted(.dateTime.year())
        }
    }
}

private func line(_ key: TripStats.LineKey) -> Line { Line(name: key.name, product: key.product) }

private func number(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)))
}

/// "21H 05" or "48 MIN", the units in small letters.
private func duration(_ minutes: Int) -> [(value: String, unit: String)] {
    minutes >= 60 ? [("\(minutes / 60)", "H"), (String(format: "%02d", minutes % 60), "")] : [("\(minutes)", " MIN")]
}

private func counted(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }

// MARK: Lettering

private extension Font {
    static func sign(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.compressed) }
}

/// Large, tight lettering, one text per line. A line that is too long gets smaller, never cut off.
private struct SignText: View {
    let lines: [Text]
    let size: CGFloat

    init(_ lines: String..., size: CGFloat) {
        self.lines = lines.map { Text($0) }
        self.size = size
    }

    /// A number with its unit in half the size.
    init(_ parts: [(value: String, unit: String)], size: CGFloat) {
        let small = Font.sign(size * 0.5)
        var text = Text(verbatim: "")
        for (index, part) in parts.enumerated() {
            text = Text("\(text)\(Text(verbatim: (index > 0 ? " " : "") + part.value))\(Text(verbatim: part.unit).font(small))")
        }
        lines = [text]
        self.size = size
    }

    var body: some View {
        VStack(alignment: .leading, spacing: -size * 0.24) {
            ForEach(lines.indices, id: \.self) { index in
                lines[index].font(.sign(size)).lineLimit(1).minimumScaleFactor(0.3)
            }
        }
        .padding(.vertical, -size * 0.1)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func lead() -> some View { font(.system(size: 21, weight: .semibold)).fixedSize(horizontal: false, vertical: true) }
    func small() -> some View { font(.system(size: 15, weight: .medium)).opacity(0.8).fixedSize(horizontal: false, vertical: true) }
}

// MARK: Page

struct RecapPageView: View {
    let page: RecapPage
    let content: TakenTripStore.RecapContent
    let active: Bool
    /// Whether the period is still running.
    let isCurrent: Bool
    let top: CGFloat
    let bottom: CGFloat
    let poster: Image?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Grows from 0 to 1 when the page comes on show.
    @State private var grown: CGFloat = 0

    private var r: Recap { content.recap }

    var body: some View {
        Group {
            switch page {
            case .map: map
            case .time: padded { time }
            case .lines: padded { lines }
            case .station: padded { station }
            case .rhythm: padded { rhythm }
            case .longest: padded { longest }
            case .footprint: footprint
            case .poster: padded { share }
            }
        }
        .foregroundStyle(page.ink)
        .onAppear { if active { grow() } }
        .onChange(of: active) { _, isActive in if isActive { grow() } else { grown = 0 } }
    }

    private func grow() {
        if reduceMotion { grown = 1 } else { withAnimation(.easeOut(duration: page == .map ? 1.6 : 0.8)) { grown = 1 } }
    }

    private func padded<V: View>(@ViewBuilder _ view: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            view()
            Spacer(minLength: 0)
        }
        .padding(.top, top + 16).padding(.horizontal, 26).padding(.bottom, bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Map

    private var map: some View {
        ZStack(alignment: .bottomLeading) {
            RideMap(segments: content.segments, drawn: grown,
                    insets: EdgeInsets(top: top + 10, leading: 34, bottom: 270, trailing: 34))
            LinearGradient(colors: [RecapPage.night.opacity(0), RecapPage.night.opacity(0.95)], startPoint: .center, endPoint: UnitPoint(x: 0.5, y: 0.8))
            VStack(alignment: .leading, spacing: 10) {
                SignText(r.headline, size: 118)
                Text("\(counted(r.trips, "trip")), drawn on your city.").lead()
                if let comparison { Text(comparison).small() }
            }
            .padding(.horizontal, 26).padding(.bottom, bottom + 24)
        }
    }

    private var comparison: String? {
        guard r.previousTrips > 0 else { return nil }
        let more = r.trips - r.previousTrips
        if more == 0 { return r.period == .week ? "As many as \(r.previousName)" : "As many as in \(r.previousName)" }
        let than = r.period == .week ? "than \(r.previousName)" : "than in \(r.previousName)"
        // A period that is still running can't be called fewer yet.
        if more < 0, isCurrent { return "So far. There were \(r.previousTrips) \(r.period == .week ? "" : "in ")\(r.previousName)." }
        return "\(abs(more)) \(more > 0 ? "more" : "fewer") \(than)"
    }

    // MARK: Time

    private var time: some View {
        let minutes = Int((r.timeOnBoard / 60).rounded())
        return VStack(alignment: .leading, spacing: 14) {
            Text("You were on board for").lead()
            SignText(duration(minutes), size: 170)
            Text("across \(number(r.kilometres)) km" + (r.walkedKm >= 0.1 ? ", and \(number(r.walkedKm)) km on foot." : ".")).lead()
            RecapCalendar(recap: r, grown: grown).padding(.top, 12)
            Text(r.period == .year ? "Each dot is a month. Bigger means more trips." : "Each dot is a day. Bigger means more trips.").small()
        }
    }

    // MARK: Lines

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Nobody knows it like you").lead().padding(.bottom, 14)
            SignText("YOUR LINE", "IS THE \(r.topLine?.key.name ?? "")", size: 104)
            VStack(alignment: .leading, spacing: 14) {
                let most = CGFloat(max(1, r.topLine?.count ?? 1))
                ForEach(r.topLines, id: \.key) { entry in
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Text(entry.key.name).font(.sign(44)).lineLimit(1).minimumScaleFactor(0.5)
                            Spacer(minLength: 0)
                            Circle().fill(page.background).frame(width: 30, height: 30)
                        }
                        .foregroundStyle(LineColors.foreground(for: line(entry.key)))
                        .padding(.leading, 26).padding(.trailing, 14)
                        .frame(width: 136 + 184 * CGFloat(entry.count) / most * grown, height: 58)
                        .background(LineColors.background(for: line(entry.key)),
                                    in: UnevenRoundedRectangle(bottomTrailingRadius: 29, topTrailingRadius: 29))
                        Text("\(entry.count)").font(.sign(38)).fixedSize()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(entry.key.name), \(counted(entry.count, "ride"))")
                }
            }
            // The bars come in from the edge of the screen.
            .padding(.leading, -26).padding(.top, 34).padding(.bottom, 18)
            Text("Rides on each line this \(r.period.rawValue)").small()
        }
    }

    // MARK: Station

    private var station: some View {
        let name = StationName.display(r.topStation?.key ?? "")
        // Sized so that the longest word fits on one line.
        let longestWord = name.split(whereSeparator: { " -/".contains($0) }).map(\.count).max() ?? 1
        let size = min(72, 290 / (CGFloat(longestWord + 1) * 0.46))
        let new = r.newStations.map(StationName.display)
        return VStack(alignment: .leading, spacing: 0) {
            Text("You kept coming back to").lead()
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.sign(size)).lineSpacing(-4).minimumScaleFactor(0.5).lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
                Rectangle().fill(LineColors.background(for: r.topStationLines.first.map(line))).frame(height: 5)
                HStack(alignment: .center, spacing: 8) {
                    FlowLayout(spacing: 6) {
                        ForEach(r.topStationLines.prefix(6), id: \.self) { LineBadge(line: line($0)) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(counted(r.topStation?.count ?? 0, "trip")).font(.system(size: 17, weight: .semibold)).fixedSize()
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Color(hex: 0x14161C))
            .background(.white, in: RoundedRectangle(cornerRadius: 10))
            .padding(.top, 18)

            if !new.isEmpty {
                Text(new.count == 1 ? "1 station was new to you" : "\(new.count) stations were new to you").lead().padding(.top, 36)
                let shown = Array(new.prefix(new.count > 5 ? 4 : 5))
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(shown, id: \.self) { stop($0) }
                    if new.count > shown.count { stop("and \(new.count - shown.count) more") }
                }
                .background(alignment: .leading) {
                    Rectangle().fill(.white).frame(width: 6).padding(.leading, 8).padding(.vertical, 12)
                        .scaleEffect(y: grown, anchor: .top)
                }
                .padding(.top, 16)
            } else if let route = r.topRoute, route.count > 1 {
                Text("Your most repeated route, \(route.count) times").lead().padding(.top, 36)
                Text(route.key).font(.system(size: 18, weight: .medium)).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
        }
    }

    private func stop(_ name: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Circle().fill(page.background).overlay(Circle().strokeBorder(.white, lineWidth: 5)).frame(width: 22, height: 22).padding(.top, 1)
            Text(name).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Rhythm

    private var rhythm: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let peak = r.peak, peak.trips > 1 {
                Text("If it’s \(Calendar.current.weekdaySymbols[peak.weekday - 1]), \(peak.hour):00,").lead().padding(.bottom, 14)
                SignText("YOU’RE ON", "THE MOVE", size: 104)
            } else {
                Text("No two days alike").lead().padding(.bottom, 14)
                SignText("WHEN YOU", "SET OFF", size: 104)
            }
            RecapHours(recap: r, ink: page.ink).frame(height: 330).opacity(0.15 + 0.85 * grown).padding(.top, 34)
            Text("When you set off, by day and hour").small().padding(.top, 14)
        }
    }

    // MARK: Longest trip

    @ViewBuilder private var longest: some View {
        if let trip = r.longestTrip {
            let minutes = Int(((trip.duration ?? 0) / 60).rounded())
            Text("Your longest trip took").lead().padding(.bottom, 14)
            SignText(duration(minutes), size: 150)
            Text(trip.departure.formatted(.dateTime.weekday(.wide).day().month(.wide))).lead().padding(.top, 12)
            RecapTripLine(trip: trip, ink: page.ink, background: page.background, grown: grown).padding(.top, 24)
        }
    }

    // MARK: Delays and CO₂

    private var footprint: some View {
        VStack(spacing: 0) {
            if r.hasDelays {
                VStack(alignment: .leading, spacing: 0) {
                    if r.lateMinutes > 0 {
                        Text("Delays cost you").lead().padding(.bottom, 12)
                        SignText([("\(r.lateMinutes)", " MIN")], size: 128)
                    } else {
                        Text("Never late, but").lead().padding(.bottom, 12)
                        SignText("\(r.cancelledRides) CANCELLED", size: 104)
                    }
                    if !r.worstDelays.isEmpty { board.padding(.top, 18) }
                    let cancelled = r.cancelledRides == 0 ? "" : " \(counted(r.cancelledRides, "ride")) \(r.cancelledRides == 1 ? "was" : "were") cancelled."
                    if r.lateMinutes > 0 {
                        Text("Your longest delays." + cancelled).small().padding(.top, 12)
                    }
                    Spacer(minLength: 16)
                }
                .padding(.top, top + 16).padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if r.savedKg >= 0.1 {
                VStack(alignment: .leading, spacing: 12) {
                    if !r.hasDelays { Spacer().frame(height: top) }
                    Text(r.hasDelays ? "But you kept" : "No delays, and you kept").lead()
                    SignText([(number(r.savedKg), " KG CO₂")], size: r.hasDelays ? 122 : 150)
                    Text("out of the air, compared with driving those \(number(r.kilometres)) km alone.").lead()
                    if !r.hasDelays { Spacer(minLength: 0) }
                }
                .padding(.horizontal, 26).padding(.top, 24).padding(.bottom, bottom + 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(r.hasDelays ? Color(hex: 0x0C1A04) : Color(hex: 0xC5EE98))
                .background(r.hasDelays ? Color(hex: 0x7DAD4C) : RecapPage.night)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// The longest delays, like the display on a platform.
    private var board: some View {
        VStack(spacing: 0) {
            rule
            ForEach(Array(r.worstDelays.enumerated()), id: \.offset) { _, delay in
                HStack(spacing: 12) {
                    LineBadge(line: line(delay.line)).frame(minWidth: 48, alignment: .leading)
                    Text(delay.towards).font(.system(size: 19, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Text("+\(delay.minutes)").font(.sign(34)).fixedSize()
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
                rule
            }
        }
    }

    private var rule: some View { Rectangle().fill(page.ink.opacity(0.35)).frame(height: 2) }

    // MARK: Poster

    private var share: some View {
        VStack(spacing: 18) {
            RecapPoster(content: content)
                .clipShape(RoundedRectangle(cornerRadius: 22))
            if let poster {
                ShareLink(item: poster, preview: SharePreview("My Flink recap", image: poster)) {
                    Text("Share picture").font(.system(size: 17, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .foregroundStyle(RecapPage.night)
                        .background(.white, in: Capsule())
                }
                .accessibilityIdentifier("sharePoster")
            }
        }
        .padding(.top, -8)
    }
}

// MARK: Drawings

/// The network in grey with the stretches ridden drawn over it, fitted to where the user has been.
struct RideMap: View {
    let segments: [RideSegment]
    /// How much of each stretch is drawn, 0 to 1.
    var drawn: CGFloat = 1
    /// Never animated: everything is drawn at once instead of as a view for each stretch.
    var isStill = false
    var insets = EdgeInsets()

    var body: some View {
        GeometryReader { geometry in
            if let network = OfflineNetwork.shared {
                let transform = self.transform(network, size: geometry.size)
                Canvas { context, _ in
                    for line in network.map.lines where line.product == .suburban || line.product == .subway {
                        guard let path = network.paths[line.name] else { continue }
                        context.stroke(path.applying(transform), with: .color(.white.opacity(0.17)),
                                       style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                    }
                }
                let most = CGFloat(max(1, segments.map(\.count).max() ?? 1))
                if isStill {
                    Canvas { context, _ in
                        for segment in segments {
                            let path = self.path(segment, network).applying(transform)
                            context.stroke(path, with: .color(Self.color(of: segment)),
                                           style: StrokeStyle(lineWidth: 1.5 + 3 * CGFloat(segment.count) / most, lineCap: .round, lineJoin: .round))
                        }
                    }
                } else {
                    ForEach(segments) { segment in
                        let path = self.path(segment, network).applying(transform)
                        let color = Self.color(of: segment)
                        let width = 3.5 + 4.5 * CGFloat(segment.count) / most
                        path.trim(from: 0, to: drawn)
                            .stroke(color.opacity(0.28), style: StrokeStyle(lineWidth: width * 2.8, lineCap: .round, lineJoin: .round))
                        path.trim(from: 0, to: drawn)
                            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                    }
                }
                Canvas { context, _ in
                    // In the small picture the ends would hide the lines.
                    guard !isStill else { return }
                    for segment in segments {
                        for end in [segment.coordinates.first, segment.coordinates.last].compactMap({ $0 }) {
                            let p = network.projection.point(end)
                            let at = CGPoint(x: p.x, y: p.y).applying(transform)
                            let dot = Path(ellipseIn: CGRect(x: at.x - 4.5, y: at.y - 4.5, width: 9, height: 9))
                            context.fill(dot, with: .color(.white))
                            context.stroke(dot, with: .color(RecapPage.night), lineWidth: 2)
                        }
                    }
                }
                .opacity(drawn)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of your rides")
    }

    private static func color(of segment: RideSegment) -> Color {
        bright(LineColors.background(for: Line(name: segment.line, product: segment.product)))
    }

    private func path(_ segment: RideSegment, _ network: OfflineNetwork) -> Path {
        Path { path in
            for (index, coordinate) in segment.coordinates.enumerated() {
                let p = network.projection.point(coordinate)
                let point = CGPoint(x: p.x, y: p.y)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }

    /// From metres to the screen, with every ride inside the insets.
    private func transform(_ network: OfflineNetwork, size: CGSize) -> CGAffineTransform {
        var box = CGRect.null
        for segment in segments {
            for coordinate in segment.coordinates {
                let p = network.projection.point(coordinate)
                box = box.union(CGRect(x: p.x, y: p.y, width: 0, height: 0))
            }
        }
        if box.isNull { box = CGRect(x: -7000, y: -7000, width: 14000, height: 14000) }
        let room = CGRect(x: insets.leading, y: insets.top,
                          width: max(50, size.width - insets.leading - insets.trailing),
                          height: max(50, size.height - insets.top - insets.bottom))
        // At least 7 km across, so a single short ride still shows where in the city it was.
        let scale = min(room.width / max(box.width, 7000), room.height / max(box.height, 7000))
        return CGAffineTransform(translationX: room.midX, y: room.midY).scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
    }

    /// Dark line colours, such as the S2's green, are lifted to be seen on the dark map.
    private static func bright(_ color: Color) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha), brightness < 0.65 else { return color }
        return Color(hue: hue, saturation: saturation * 0.85, brightness: 0.68)
    }
}

/// A dot for each day of the week or month, or each month of the year, sized by its trips.
private struct RecapCalendar: View {
    let recap: Recap
    let grown: CGFloat

    var body: some View {
        let calendar = Calendar.current
        let most = CGFloat(max(1, recap.buckets.map(\.trips).max() ?? 1))
        if recap.period == .year {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 10) {
                ForEach(recap.buckets, id: \.start) { bucket in
                    VStack(spacing: 2) {
                        dot(bucket.trips, most: most, largest: 66).frame(height: 68)
                        Text(bucket.start.formatted(.dateTime.month(.abbreviated))).font(.system(size: 14, weight: .bold))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(bucket.start.formatted(.dateTime.month(.wide))), \(counted(bucket.trips, "trip"))")
                }
            }
        } else {
            let first = calendar.firstWeekday - 1
            let blanks = recap.buckets.first.map { (calendar.component(.weekday, from: $0.start) - 1 - first + 7) % 7 } ?? 0
            let week = recap.period == .week
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(first + index) % 7])
                        .font(.system(size: 14, weight: .bold)).accessibilityHidden(true)
                }
                ForEach(0..<blanks, id: \.self) { index in Color.clear.frame(height: 1).id("blank\(index)") }
                ForEach(recap.buckets, id: \.start) { bucket in
                    dot(bucket.trips, most: most, largest: 45)
                        .frame(height: week ? 90 : 47)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(bucket.start.formatted(.dateTime.day().month(.wide))), \(counted(bucket.trips, "trip"))")
                }
            }
        }
    }

    private func dot(_ trips: Int, most: CGFloat, largest: CGFloat) -> some View {
        let size = trips == 0 ? 7 : largest * (0.42 + 0.58 * CGFloat(trips) / most)
        return Circle().frame(width: size, height: size).opacity(trips == 0 ? 0.3 : 1)
            .scaleEffect(trips == 0 ? 1 : 0.2 + 0.8 * grown)
    }
}

/// Weekdays down, hours across: a dot for when trips set off, the busiest in white.
private struct RecapHours: View {
    let recap: Recap
    let ink: Color

    var body: some View {
        let used = (0..<24).filter { hour in recap.hours.contains { $0[hour] > 0 } }
        let from = min(6, used.first ?? 6), to = max(22, used.last ?? 22)
        let first = Calendar.current.firstWeekday - 1
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let most = CGFloat(max(1, recap.peak?.trips ?? 1))
        Canvas { context, size in
            let left: CGFloat = 24, axis: CGFloat = 26
            let column = (size.width - left) / CGFloat(to - from + 1), row = (size.height - axis) / 7
            let largest = min(column * 1.15, row * 0.9)
            for line in 0..<7 {
                let day = (first + line) % 7
                let y = row * (CGFloat(line) + 0.5)
                context.draw(Text(symbols[day]).font(.system(size: 14, weight: .bold)).foregroundStyle(ink), at: CGPoint(x: 0, y: y), anchor: .leading)
                for hour in from...to {
                    let trips = recap.hours[day][hour]
                    let isPeak = recap.peak.map { $0.weekday == day + 1 && $0.hour == hour && $0.trips > 1 } ?? false
                    let side = trips == 0 ? 3 : largest * (0.45 + 0.55 * CGFloat(trips) / most)
                    let x = left + column * (CGFloat(hour - from) + 0.5)
                    context.fill(Path(ellipseIn: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)),
                                 with: .color(isPeak ? .white : ink.opacity(trips == 0 ? 0.35 : 1)))
                }
            }
            for hour in [0, 6, 12, 18, 22] where hour >= from && hour <= to && (hour != 22 || to == 22) {
                let x = left + column * (CGFloat(hour - from) + 0.5)
                context.draw(Text(verbatim: "\(hour):00").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink),
                             at: CGPoint(x: min(max(x, left + 14), size.width - 21), y: size.height - 8))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recap.peak.map { "Most trips on \(Calendar.current.weekdaySymbols[$0.weekday - 1]) at \($0.hour):00" } ?? "Trips by day and hour")
    }
}

/// A trip as a line with its stops; the longer a ride took, the longer its stretch.
private struct RecapTripLine: View {
    let trip: TakenTrip
    let ink: Color
    let background: Color
    let grown: CGFloat

    var body: some View {
        // With many changes only the rides are shown, so that all of them fit.
        let legs = trip.legs.count > 5 ? trip.rides : trip.legs.filter { $0.isTransit || ($0.duration ?? 0) >= 60 }
        let total = max(1, legs.compactMap(\.duration).reduce(0, +))
        let least = legs.reduce(CGFloat(30)) { $0 + ($1.isTransit ? 72 : 50) }
        let spare = max(0, min(410 - least, 170))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(legs.enumerated()), id: \.offset) { _, leg in
                let height = (leg.isTransit ? 72 : 50) + spare * CGFloat((leg.duration ?? 0) / total)
                HStack(alignment: .top, spacing: 18) {
                    ring
                    VStack(alignment: .leading, spacing: 7) {
                        name(leg.origin)
                        HStack(spacing: 10) {
                            if leg.isTransit { LineBadge(line: Line(name: leg.lineName ?? "", product: leg.product)) }
                            let minutes = Int(((leg.duration ?? 0) / 60).rounded())
                            Text(leg.isTransit ? "\(minutes) min" : "\(minutes) min walk").font(.system(size: 16, weight: .semibold)).opacity(0.8)
                        }
                        .padding(.bottom, 8)
                    }
                }
                .frame(minHeight: height, alignment: .top)
                .background(alignment: .topLeading) { rail(leg) }
                .accessibilityElement(children: .combine)
            }
            if let last = legs.last {
                HStack(alignment: .top, spacing: 18) { ring; name(last.destination) }
            }
        }
    }

    private var ring: some View {
        Circle().fill(background).overlay(Circle().strokeBorder(ink, lineWidth: 5)).frame(width: 26, height: 26)
    }

    private func name(_ text: String) -> some View {
        Text(StationName.display(text)).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func rail(_ leg: TakenLeg) -> some View {
        Group {
            if leg.isTransit {
                Rectangle().fill(LineColors.background(for: Line(name: leg.lineName ?? "", product: leg.product))).frame(width: 14)
            } else {
                Path { path in
                    path.move(to: CGPoint(x: 7, y: 6))
                    path.addLine(to: CGPoint(x: 7, y: 500))
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [0.1, 10.5]))
                .frame(width: 14).clipped()
            }
        }
        .padding(.leading, 6).padding(.top, 13).padding(.bottom, -13)
        .scaleEffect(y: grown, anchor: .top)
    }
}

/// The period on one picture, for sharing.
struct RecapPoster: View {
    let content: TakenTripStore.RecapContent

    var body: some View {
        let r = content.recap
        let minutes = Int((r.timeOnBoard / 60).rounded())
        VStack(alignment: .leading, spacing: 0) {
            RideMap(segments: content.segments, insets: EdgeInsets(top: 24, leading: 24, bottom: 14, trailing: 24))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 18) {
                SignText(r.headline, "IN BERLIN", size: 82)
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                    GridRow {
                        stat("\(r.trips)", r.trips == 1 ? "trip" : "trips")
                        stat(minutes >= 60 ? "\(minutes / 60) h \(minutes % 60)" : "\(minutes) min", "on board")
                    }
                    GridRow {
                        stat("\(number(r.kilometres)) km", "by train and bus")
                        stat("\(number(r.savedKg)) kg", "CO₂ saved")
                    }
                }
                HStack(spacing: 7) {
                    ForEach(r.topLines.prefix(4), id: \.key) { LineBadge(line: line($0.key)) }
                    Spacer()
                    Text("Flink").font(.system(size: 17, weight: .bold))
                }
            }
            .padding(.horizontal, 22).padding(.bottom, 22).padding(.top, 8)
        }
        .foregroundStyle(.white)
        .background(Color(hex: 0x1B2030))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.sign(36)).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.system(size: 14, weight: .medium)).opacity(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

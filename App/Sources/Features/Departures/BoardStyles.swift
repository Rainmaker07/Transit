import SwiftUI
import TransitKit

/// The look of a departure board, after the displays found at Berlin stops and platforms.
enum BoardKind: String, CaseIterable, Identifiable {
    case busTram, subway, suburban, regional

    var id: String { rawValue }

    init(product: Product?) {
        switch product {
        case .subway: self = .subway
        case .suburban: self = .suburban
        case .regional, .express: self = .regional
        case .bus, .tram, .ferry, nil: self = .busTram
        }
    }

    var title: String {
        switch self {
        case .busTram: return "Bus & Tram"
        case .subway: return "U-Bahn"
        case .suburban: return "S-Bahn"
        case .regional: return "Regional"
        }
    }

    var panel: Color {
        switch self {
        case .busTram: return Color(hex: 0x0A0700)
        case .subway: return Color(hex: 0x0B1E3B)
        case .suburban: return Color(hex: 0x101418)
        case .regional: return Color(hex: 0x0C2D6B)
        }
    }

    var text: Color {
        switch self {
        case .busTram: return Color(hex: 0xFFB000)
        case .subway, .suburban, .regional: return .white
        }
    }

    var secondaryText: Color {
        switch self {
        case .busTram: return Color(hex: 0xB37B00)
        case .subway: return Color(hex: 0x9FB3D1)
        case .suburban: return Color(hex: 0xA7B0BA)
        case .regional: return Color(hex: 0xB9C8E6)
        }
    }

    var font: Font {
        switch self {
        case .busTram: return .system(size: 17, weight: .bold, design: .monospaced)
        default: return .system(size: 18, weight: .semibold)
        }
    }
}

/// A board: a dark display panel in a bezel, listing departures in the style of its mode.
struct DepartureBoard: View {
    let kind: BoardKind
    let departures: [Departure]
    let now: Date
    let destination: (Departure) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(kind == .busTram ? "LINIE   ZIEL" : kind.title.uppercased())
                Spacer()
                Text(now.formatted(date: .omitted, time: .shortened))
                    .monospacedDigit()
            }
            .font(.system(size: 12, weight: .bold, design: kind == .busTram ? .monospaced : .default))
            .foregroundStyle(kind.secondaryText)
            .padding(.bottom, 8)

            ForEach(Array(departures.enumerated()), id: \.element.id) { index, departure in
                NavigationLink {
                    destination(departure)
                } label: {
                    row(departure, featured: index == 0 && kind != .busTram)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("departureRow")
                if index == 0 && kind != .busTram && departures.count > 1 {
                    Rectangle().fill(.white.opacity(0.15)).frame(height: 1).padding(.vertical, 6)
                }
            }
        }
        .padding(14)
        .background(kind.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            if kind == .busTram {
                LEDDots().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).allowsHitTesting(false)
            }
        }
        .padding(9)
        .background(Color(hex: 0x2C2C2E), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
    }

    @ViewBuilder
    private func row(_ departure: Departure, featured: Bool) -> some View {
        let minutes = minutesText(departure)
        if kind == .busTram {
            DirectionLine(name: departure.direction ?? "", struck: departure.cancelled) {
                Text(departure.line?.name ?? "").fixedSize().frame(minWidth: 46, alignment: .leading)
            } trailing: {
                if !departure.disruptions.isEmpty { Text("!").foregroundStyle(.orange) }
                Spacer(minLength: 4)
                if let occupancy = departure.occupancy { OccupancyIcon(occupancy: occupancy) }
                Text(departure.cancelled ? "fällt aus" : minutes)
            }
            .font(kind.font)
            .foregroundStyle(departure.cancelled ? kind.secondaryText : kind.text)
            .shadow(color: kind.text.opacity(0.7), radius: 4)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        } else {
            VStack(alignment: .leading, spacing: 4) {
                DirectionLine(name: departure.direction ?? "", font: featured ? .system(size: 24, weight: .bold) : kind.font,
                              struck: departure.cancelled) {
                    badge(departure.line, large: featured)
                } trailing: {
                    if !departure.disruptions.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Disruption")
                    }
                    Spacer(minLength: 4)
                    if let occupancy = departure.occupancy { OccupancyIcon(occupancy: occupancy) }
                    if departure.cancelled {
                        Text("Cancelled").font(.caption.bold()).foregroundStyle(Color(hex: 0xFF6B5E))
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(minutes)
                                .font(.system(size: featured ? 28 : 20, weight: .heavy))
                                .foregroundStyle(kind == .subway && featured ? Color(hex: 0xFFD60A) : kind.text)
                            if let delay = Format.delay(departure.delay) {
                                Text(delay).font(.caption.bold()).foregroundStyle(Color(hex: 0xFF6B5E))
                            }
                        }
                        .monospacedDigit()
                    }
                }
                if featured {
                    HStack(spacing: 8) {
                        if let platform = departure.platform {
                            Text("Gleis \(platform)")
                                .foregroundStyle(departure.platformChanged ? Color.orange : kind.secondaryText)
                        }
                        if kind == .subway, minutes == "now" || minutes == "1" {
                            Text("ZUG FÄHRT EIN")
                                .font(.caption.weight(.heavy))
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(Color(hex: 0xFFD60A), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(kind.panel)
                        }
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(kind.text)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private func badge(_ line: Line?, large: Bool) -> some View {
        let name = line?.name ?? "?"
        let rounded = kind == .suburban || line?.product == .bus
        Text(name)
            .font(.system(size: large ? 18 : 14, weight: .heavy))
            .foregroundStyle(LineColors.foreground(for: line))
            .padding(.horizontal, large ? 9 : 6).padding(.vertical, large ? 4 : 2)
            .frame(minWidth: large ? 52 : 40)
            .background(LineColors.background(for: line), in: RoundedRectangle(cornerRadius: rounded ? 12 : 5))
            .overlay {
                if kind == .subway {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(.white, lineWidth: large ? 2 : 1.5)
                }
            }
    }

    private func minutesText(_ departure: Departure) -> String {
        guard let time = departure.bestTime else { return "–" }
        let minutes = Int(time.timeIntervalSince(now) / 60)
        if minutes <= 0 { return kind == .busTram ? "sofort" : "now" }
        if minutes >= 60 { return Format.time(time) }
        return String(minutes)
    }
}

/// The dot grid of an LED matrix display.
struct LEDDots: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 3
            var path = Path()
            var y: CGFloat = 0
            while y < size.height {
                path.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.8))
                y += spacing
            }
            var x: CGFloat = 0
            while x < size.width {
                path.addRect(CGRect(x: x, y: 0, width: 0.8, height: size.height))
                x += spacing
            }
            context.fill(path, with: .color(.black.opacity(0.45)))
        }
    }
}

/// Line, destination and what follows on one row, as long as the destination's longest word fits beside
/// the others; otherwise the destination goes underneath, so that it never breaks in the middle of a word.
private struct DirectionLine<Badge: View, Trailing: View>: View {
    let name: String
    var font: Font?
    var struck = false
    @ViewBuilder let badge: Badge
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                badge
                WholeWords {
                    Text(longestWord).font(font).lineLimit(1).fixedSize().hidden().accessibilityHidden(true)
                    destination
                }
                trailing
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    badge
                    trailing
                }
                destination
            }
        }
    }

    private var destination: some View {
        Text(name).font(font).strikethrough(struck).fixedSize(horizontal: false, vertical: true)
    }

    /// A line may also break after a hyphen or a slash.
    private var longestWord: String {
        let words = name.replacingOccurrences(of: "-", with: "- ").replacingOccurrences(of: "/", with: "/ ")
        return words.split(separator: " ").map(String.init).max { $0.count < $1.count } ?? name
    }
}

/// Takes the width of its first view, a word, as the narrowest and ideal width of its second, the whole text.
private struct WholeWords: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let word = subviews[0].sizeThatFits(.unspecified).width
        return subviews[1].sizeThatFits(ProposedViewSize(width: max(word, proposal.width ?? word), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: .unspecified)
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

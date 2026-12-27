import CoreLocation
import SwiftUI
import TransitKit

extension Coordinate {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension CLLocationCoordinate2D {
    static let berlin = CLLocationCoordinate2D(latitude: 52.5200, longitude: 13.4050)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum LineColors {
    private static let lines: [String: UInt32] = [
        "U1": 0x7DAD4C, "U2": 0xDA421E, "U3": 0x16683D, "U4": 0xF0D722, "U5": 0x7E5330,
        "U6": 0x8C6DAB, "U7": 0x528DBA, "U8": 0x224F86, "U9": 0xF3791D,
        "S1": 0xDE4DA4, "S2": 0x005F27, "S25": 0x005F27, "S26": 0x005F27, "S3": 0x0A4C99,
        "S41": 0xAD5937, "S42": 0xCB6418, "S45": 0xCD9C53, "S46": 0xCD9C53, "S47": 0xCD9C53,
        "S5": 0xEB7405, "S7": 0x816DA6, "S75": 0x816DA6, "S8": 0x66AA22, "S85": 0x66AA22, "S9": 0x992746,
    ]

    static func background(for line: Line?) -> Color {
        guard let line else { return .gray }
        if let hex = lines[line.name.replacingOccurrences(of: " ", with: "")] { return Color(hex: hex) }
        return background(for: line.product)
    }

    static func background(for product: Product?) -> Color {
        switch product {
        case .suburban: return Color(hex: 0x008D4F)
        case .subway: return Color(hex: 0x115D91)
        case .tram: return Color(hex: 0xCC0A22)
        case .bus: return Color(hex: 0x95276E)
        case .ferry: return Color(hex: 0x528DBA)
        case .regional, .express: return Color(hex: 0xEC192E)
        case nil: return .gray
        }
    }

    static func foreground(for line: Line?) -> Color {
        line?.name == "U4" ? .black : .white
    }
}

struct LineBadge: View {
    let line: Line?
    var compact = false

    var body: some View {
        Text(line?.name ?? "?")
            .font(compact ? .caption.bold() : .subheadline.bold())
            .monospacedDigit()
            .fixedSize()
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, compact ? 1 : 3)
            .frame(minWidth: compact ? 30 : 40)
            .foregroundStyle(LineColors.foreground(for: line))
            .background(LineColors.background(for: line), in: RoundedRectangle(cornerRadius: line?.product == .bus ? 10 : 4))
            .accessibilityLabel("\(line?.productName ?? line?.product?.displayName ?? "Line") \(line?.name ?? "")")
    }
}

enum Format {
    static func time(_ date: Date?) -> String {
        guard let date else { return "–" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// The time without "AM"/"PM", for the large figures.
    static func clock(_ date: Date?) -> String {
        guard let date else { return "–" }
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    }

    static func duration(_ interval: TimeInterval?) -> String {
        guard let interval else { return "–" }
        let minutes = Int((interval / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    /// "now", "in 4 min" or the clock time for later departures.
    static func relative(_ date: Date?, now: Date = .now) -> String {
        guard let date else { return "–" }
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.down))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "\(minutes) min" }
        return time(date)
    }

    static func delay(_ seconds: Int?) -> String? {
        guard let seconds, abs(seconds) >= 60 else { return nil }
        let minutes = seconds / 60
        return minutes > 0 ? "+\(minutes)" : "\(minutes)"
    }
}

struct DelayText: View {
    let seconds: Int?
    /// Shows "+0" in green for a time that has live data and is on time (under a minute off). A time
    /// without live data shows nothing.
    var showsOnTime = false

    var body: some View {
        if let text = Format.delay(seconds) {
            Text(text)
                .font(.caption.bold())
                .foregroundStyle((seconds ?? 0) > 0 ? Color.red : Color.green)
        } else if showsOnTime, seconds != nil {
            Text("+0")
                .font(.caption.bold())
                .foregroundStyle(.green)
                .accessibilityLabel("On time")
        }
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label("Something went wrong", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if let retry { Button("Try Again", action: retry) }
        }
    }
}

struct ProductIcons: View {
    let products: Products?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(products?.all ?? [], id: \.self) { product in
                Text(shortName(product))
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 16)
                    .background(LineColors.background(for: product), in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .accessibilityHidden(true)
    }

    private func shortName(_ product: Product) -> String {
        switch product {
        case .suburban: return "S"
        case .subway: return "U"
        case .tram: return "T"
        case .bus: return "B"
        case .ferry: return "F"
        case .regional: return "R"
        case .express: return "IC"
        }
    }
}

/// One to three people filled in, for how full a bus or train is expected to be.
struct OccupancyIcon: View {
    let occupancy: Occupancy
    var showsLabel = false

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...3, id: \.self) { index in
                Image(systemName: index <= occupancy.level ? "person.fill" : "person")
            }
            if showsLabel {
                Text(occupancy.label).padding(.leading, 3)
            }
        }
        .font(.caption2)
        .foregroundStyle(color)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Occupancy: \(occupancy.label)")
    }

    private var color: Color {
        switch occupancy {
        case .low: return .green
        case .high: return .orange
        case .veryHigh, .full: return .red
        }
    }
}

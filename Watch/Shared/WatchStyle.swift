import SwiftUI
import TransitKit

extension View {
    /// Flink's glass panel on the watch: Liquid Glass on watchOS 26 and later, frosted before.
    @ViewBuilder
    func watchPanel(cornerRadius: CGFloat = 18, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(watchOS 26.0, *) {
            self.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            frostedPanel(cornerRadius: cornerRadius, tint: tint)
        }
        #else
        frostedPanel(cornerRadius: cornerRadius, tint: tint)
        #endif
    }

    private func frostedPanel(cornerRadius: CGFloat, tint: Color?) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background((tint ?? .white.opacity(0.06)).opacity(0.85), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 1))
    }

    /// The panel as a full-width row of a screen.
    func watchCard(tint: Color? = nil) -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .watchPanel(tint: tint)
    }

    /// Long names go onto another line instead of being cut off.
    func wraps() -> some View { fixedSize(horizontal: false, vertical: true) }
}

/// The colour field of the iPhone app, dimmed for the watch's black screen. Gradients rather than
/// blurred shapes, which would cost an older watch too much.
struct WatchBackdrop: View {
    var body: some View {
        GeometryReader { geometry in
            let radius = geometry.size.width * 0.85
            ZStack {
                Color.black
                glow(0x9DC3EF, at: .topLeading, radius)
                glow(0xCDE6BF, at: .trailing, radius)
                glow(0xF6C9A4, at: .bottomLeading, radius)
                glow(0xD7CCF4, at: .topTrailing, radius * 0.7)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(_ hex: UInt32, at point: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(colors: [Color(hex: hex).opacity(0.38), .clear], center: point, startRadius: 0, endRadius: radius)
    }
}

/// The badges of a connection's lines, wrapping onto more rows when there are many.
struct LineRow: View {
    let journey: Journey

    var body: some View {
        let legs = journey.transitLegs
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(stride(from: 0, to: legs.count, by: 3)), id: \.self) { start in
                HStack(spacing: 3) {
                    ForEach(start..<min(start + 3, legs.count), id: \.self) { index in
                        LineBadge(line: legs[index].line, compact: true)
                    }
                }
            }
        }
    }
}

/// The words for one step of a trip, shared by the app and the watch face.
struct StepText {
    var title: String
    var place: String
    var details: [String]
    var line: Line?
    /// What the countdown runs to.
    var end: Date?
    var symbol: String

    init(_ step: TripStep, journey: Journey, trip: WatchState.Trip?, now: Date = .now) {
        end = step.end
        let leg = step.leg.flatMap { journey.legs.indices.contains($0) ? journey.legs[$0] : nil }
        line = leg?.line
        details = []
        switch step {
        case .leave, .board:
            if case .leave = step {
                title = "Leave in"
                symbol = "figure.walk.departure"
            } else {
                title = "Board in"
                symbol = "tram.fill"
            }
            place = leg?.origin.name ?? ""
            if leg?.cancelled == true {
                title = "Cancelled"
                details.append("Look for another connection.")
            }
            if let direction = leg?.direction { details.append("to \(direction)") }
            let time = leg.flatMap { $0.departure ?? $0.plannedDeparture }
            let platform = leg?.departurePlatform.map { "platform \($0)" }
            details.append([time.map { "at \(Format.time($0))" }, platform].compactMap { $0 }.joined(separator: ", "))
            if let index = step.leg, let hint = trip?.hints[index] { details.append(hint) }
        case let .ride(index, _):
            title = "Get off in"
            symbol = "arrow.down.forward.circle"
            place = leg?.destination.name ?? ""
            if let stops = leg?.stopsLeft(at: now), stops > 0 { details.append(stops == 1 ? "Next stop" : "\(stops) stops") }
            if let exit = trip?.exits[index] { details.append("Exit: \(exit)") }
        case .walk:
            title = "On foot"
            symbol = "figure.walk"
            place = leg?.destination.name ?? ""
            if let distance = leg?.distance, distance > 0 { details.append("\(distance) m") }
        case .arrived:
            title = "You're there"
            symbol = "checkmark.circle.fill"
            place = journey.legs.last?.destination.name ?? ""
        }
        details.removeAll(where: \.isEmpty)
    }
}

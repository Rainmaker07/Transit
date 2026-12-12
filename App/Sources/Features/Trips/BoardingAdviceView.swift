import SwiftUI
import TransitKit

/// Where to board so that the recommended exit is close when getting off.
struct BoardingAdviceView: View {
    let advice: LegBoardingAdvice
    let arrivalStation: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let recommended = advice.recommended {
                Text(recommended.section.instruction.uppercased())
                    .font(.footnote.weight(.heavy))
                    .foregroundStyle(.blue)
                Label {
                    Text(recommended.exit.name)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: TrainDiagram.icon(for: recommended.exit.kind))
                        .foregroundStyle(.blue)
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .accessibilityIdentifier("recommendedExit")
                Text(explanation(for: recommended))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No exit stands out at \(arrivalStation). The exits are marked below.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TrainDiagram(options: advice.options, highlighted: advice.recommended)

            if let source = advice.platform.source {
                Label("Exit positions from \(source)", systemImage: "map")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !advice.platform.verified {
                Label("Exit positions for this platform are unverified.", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.8)))
        .shadow(color: .blue.opacity(0.12), radius: 10, y: 4)
        .accessibilityIdentifier("boardingAdvice")
    }

    private func explanation(for option: BoardingOption) -> String {
        var parts: [String] = []
        switch advice.reason {
        case let .transfer(line):
            parts.append("Closest to the \(line) at \(arrivalStation).")
        case let .towards(place):
            parts.append("On your way to \(place).")
        case .yourChoice:
            parts.append("At \(arrivalStation), as you chose in your history.")
        default:
            parts.append("At \(arrivalStation).")
        }
        let leadsTo = option.exit.leadsTo.filter { !option.exit.name.localizedCaseInsensitiveContains($0) }
        if !leadsTo.isEmpty {
            parts.append("Leads to \(leadsTo.joined(separator: ", ")).")
        }
        return parts.joined(separator: " ")
    }
}

/// A train seen from the side, running to the right: six cars, the recommended ones highlighted,
/// and the platform exits marked underneath.
struct TrainDiagram: View {
    let options: [BoardingOption]
    var highlighted: BoardingOption?
    var cars = 6

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width - 18
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 3) {
                        ForEach(0..<cars, id: \.self) { car in
                            UnevenRoundedRectangle(
                                topLeadingRadius: 4, bottomLeadingRadius: 4,
                                bottomTrailingRadius: car == cars - 1 ? 11 : 4,
                                topTrailingRadius: car == cars - 1 ? 11 : 4
                            )
                            .fill(isHighlighted(car) ? Color.blue : Color.secondary.opacity(0.2))
                        }
                        Image(systemName: "arrow.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                            .frame(width: 15)
                    }
                    .frame(height: 22)

                    ForEach(options) { option in
                        Image(systemName: Self.icon(for: option.exit.kind))
                            .font(.caption2)
                            .foregroundStyle(option.id == highlighted?.id ? Color.blue : Color.secondary)
                            .position(x: min(max(CGFloat(option.positionAlongTrain) * width, 7), width - 7), y: 36)
                    }
                }
            }
            .frame(height: 44)
            HStack {
                Text("Rear").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("Front").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.trailing, 18)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(highlighted.map { "\($0.section.instruction) for \($0.exit.name)" } ?? "Train diagram")
    }

    /// Cars whose doors are closest to the highlighted exit: the car it is under and its nearest neighbour.
    private func isHighlighted(_ car: Int) -> Bool {
        guard let highlighted else { return false }
        let position = highlighted.positionAlongTrain * Double(cars)
        let center = min(Int(position), cars - 1)
        let neighbour = position - Double(center) >= 0.5 ? min(center + 1, cars - 1) : max(center - 1, 0)
        return car == center || car == neighbour
    }

    static func icon(for kind: ExitKind) -> String {
        switch kind {
        case .stairs: return "figure.stairs"
        case .escalator: return "arrow.up.forward.square"
        case .elevator: return "arrow.up.arrow.down.square"
        case .ramp: return "figure.roll"
        }
    }
}

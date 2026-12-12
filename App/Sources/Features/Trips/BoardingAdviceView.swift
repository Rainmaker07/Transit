import SwiftUI
import TransitKit

/// Where to board so that the chosen exit is close when getting off.
struct BoardingAdviceView: View {
    let advice: LegBoardingAdvice
    let arrivalStation: String

    @State private var selectedExitId: String?

    private var selected: BoardingOption? {
        if let selectedExitId, let option = advice.option(for: selectedExitId) { return option }
        return advice.recommended
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let selected {
                Text(selected.section.instruction.uppercased())
                    .font(.footnote.weight(.heavy))
                    .foregroundStyle(.blue)
                Text(explanation(for: selected))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Which exit do you want at \(arrivalStation)?")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            TrainDiagram(options: advice.options, highlighted: selected)

            Picker("Exit at \(arrivalStation)", selection: Binding(
                get: { selected?.exit.id },
                set: { selectedExitId = $0 }
            )) {
                if selected == nil { Text("Choose an exit").tag(String?.none) }
                ForEach(advice.options) { option in
                    Text("\(option.exit.name) · \(option.section.displayName)").tag(Optional(option.exit.id))
                }
            }
            .pickerStyle(.menu)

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
    }

    private func explanation(for option: BoardingOption) -> String {
        var parts: [String] = []
        if case let .transfer(line) = advice.reason, option.id == advice.recommended?.id {
            parts.append("Exit \"\(option.exit.name)\" is closest to the \(line) at \(arrivalStation).")
        } else if case let .towards(place) = advice.reason, option.id == advice.recommended?.id {
            parts.append("Exit \"\(option.exit.name)\" is on your way to \(place).")
        } else {
            parts.append("Exit \"\(option.exit.name)\" at \(arrivalStation).")
        }
        if !option.exit.leadsTo.isEmpty {
            parts.append("Leads to \(option.exit.leadsTo.joined(separator: ", ")).")
        }
        parts.append(option.exit.kind.displayName + ".")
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
                        Image(systemName: icon(for: option.exit.kind))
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

    private func icon(for kind: ExitKind) -> String {
        switch kind {
        case .stairs: return "figure.stairs"
        case .escalator: return "arrow.up.forward.square"
        case .elevator: return "arrow.up.arrow.down.square"
        case .ramp: return "figure.roll"
        }
    }
}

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
            Label("Where to board", systemImage: "tram.fill.tunnel")
                .font(.subheadline.bold())

            if let selected {
                Text(selected.section.instruction)
                    .font(.title3.bold())
                    .foregroundStyle(Color.accentColor)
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

            if !advice.platform.verified {
                Label("Exit positions for this platform are unverified.", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private func explanation(for option: BoardingOption) -> String {
        var parts: [String] = []
        if case let .transfer(line) = advice.reason, option.id == advice.recommended?.id {
            parts.append("Exit \"\(option.exit.name)\" is closest to the \(line) at \(arrivalStation).")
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

/// A train seen from the side, running to the right, with the platform exits marked.
struct TrainDiagram: View {
    let options: [BoardingOption]
    var highlighted: BoardingOption?

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .topLeading) {
                    HStack(spacing: 3) {
                        ForEach(TrainSection.allCases, id: \.self) { section in
                            RoundedRectangle(cornerRadius: section == .front ? 10 : 4)
                                .fill(section == highlighted?.section ? Color.accentColor : Color.secondary.opacity(0.25))
                                .overlay(
                                    Text(section.displayName)
                                        .font(.caption2.bold())
                                        .foregroundStyle(section == highlighted?.section ? Color.white : Color.secondary)
                                )
                        }
                    }
                    .frame(height: 28)

                    ForEach(options) { option in
                        let isHighlighted = option.id == highlighted?.id
                        Image(systemName: icon(for: option.exit.kind))
                            .font(.caption)
                            .foregroundStyle(isHighlighted ? Color.accentColor : Color.secondary)
                            .position(x: min(max(CGFloat(option.positionAlongTrain) * width, 8), width - 8), y: 42)
                    }
                }
            }
            .frame(height: 52)
            HStack {
                Text("Rear").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Label("Direction of travel", systemImage: "arrow.right")
                    .labelStyle(.titleAndIcon)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(highlighted.map { "\($0.section.instruction) for \($0.exit.name)" } ?? "Train diagram")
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

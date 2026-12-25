import SwiftUI
import TransitKit

/// Where to board so that the recommended exit is close when getting off.
struct BoardingAdviceView: View {
    let advice: LegBoardingAdvice
    let arrivalStation: String
    /// Remarks of the rides to and from the station, checked for broken lifts and escalators.
    var remarks: [Remark] = []
    /// Live lifts and escalators near the platform, when the user added keys.
    var facilities: [Facility]?
    /// How long from the doors to the exit, at the user's pace.
    var walk: ExitWalk?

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
                    Image(systemName: TrainDiagram.icon(for: recommended.exit))
                        .foregroundStyle(.blue)
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .accessibilityIdentifier("recommendedExit")
                Text(explanation(for: recommended))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = advice.escalatorNote {
                    Label(note, systemImage: "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("escalatorNote")
                }
                if let walk {
                    Label(walkText(walk), systemImage: "figure.walk")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("exitWalk")
                }
                if let headline = outageHeadline(for: recommended.exit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(headline,
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.orange)
                        if let other = AccessOutage.alternative(to: recommended, in: advice.options) {
                            Text("Instead: \(other.exit.name) – \(other.section.instruction.lowercased()).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("accessOutage")
                } else if let facilities, let working = LiftStatus.match(recommended.exit, in: facilities), !working.isOutOfOrder,
                          working.state == .active {
                    Label("\(recommended.exit.kind.displayName) working, live from \(Self.name(of: working.source))", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("liftWorking")
                }
            } else {
                Text("No exit stands out at \(arrivalStation). The exits are marked below.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TrainDiagram(options: advice.options, highlighted: advice.recommended)

            if let side = advice.doorSide {
                Label(side.instruction, systemImage: side == .left ? "arrow.left.to.line" : "arrow.right.to.line")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("doorSide")
            }

            // Data sources are credited in Settings › Credits.
            if advice.platform.source == nil && !advice.platform.verified {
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

    private static func name(of source: Facility.Source) -> String {
        source == .deutscheBahn ? "Deutsche Bahn" : "accessibility.cloud"
    }

    /// A broken lift or escalator at the exit: live first, then the timetable's notices.
    private func outageHeadline(for exit: PlatformExit) -> String? {
        if let facilities, let broken = LiftStatus.outage(for: exit, in: facilities) {
            return "\(broken.headline) – live from \(Self.name(of: broken.source))"
        }
        if let remark = AccessOutage.outage(for: exit, at: arrivalStation, in: remarks) {
            return remark.headline ?? "\(exit.kind.displayName) reported out of order"
        }
        return nil
    }

    /// "About 1 min from the doors off the platform by the stairs. From the middle of the train: 2 min."
    private func walkText(_ walk: ExitWalk) -> String {
        let way = (advice.recommended?.exit.kind ?? .stairs).displayName.lowercased()
        var text = "About \(walk.minutes) min from the doors off the platform by the \(way), at your pace."
        if walk.savedAgainstMiddle >= 30 {
            text += " From the middle of the train: \(max(1, Int((walk.fromMiddle / 60).rounded()))) min."
        }
        return text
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

                    // Exits at (nearly) the same spot stand side by side.
                    let places = MarkerLayout.spread(options.map { $0.positionAlongTrain * Double(width) },
                                                     gap: 18, within: 8...max(8, Double(width) - 8))
                    ForEach(Array(zip(options, places)), id: \.0.id) { option, x in
                        Image(systemName: Self.icon(for: option.exit))
                            .font(.caption2)
                            .foregroundStyle(option.id == highlighted?.id ? Color.blue : Color.secondary)
                            // No way off the platform: it only runs towards it.
                            .opacity(option.exit.isWayOff ? 1 : 0.4)
                            .position(x: CGFloat(x), y: 36)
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

    static func icon(for exit: PlatformExit) -> String {
        switch exit.kind {
        case .stairs: return "figure.stairs"
        case .escalator:
            switch exit.escalatorDirection {
            case .up: return "arrow.up.square"
            case .down: return "arrow.down.square"
            case nil: return "arrow.up.forward.square"
            }
        case .elevator: return "arrow.up.arrow.down.square"
        case .ramp: return "figure.roll"
        }
    }
}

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

    /// Explanation, walking time, doors and the other exits, under "More".
    @State private var expanded = false

    /// What is needed on the platform: where to stand and which way out. The rest is one tap away.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let recommended = advice.recommended {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(recommended.section.instruction)
                        .font(.headline)
                        .foregroundStyle(.blue)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    moreButton
                }
                Text(wayOut(recommended.exit))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("recommendedExit")
                // Warnings stay in sight: an escalator the wrong way or a broken lift changes where to go.
                if let note = advice.escalatorNote {
                    Label(note, systemImage: "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("escalatorNote")
                }
                if let headline = outageHeadline(for: recommended.exit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(headline, systemImage: "exclamationmark.triangle.fill")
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
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("No exit stands out at \(arrivalStation).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    moreButton
                }
            }

            TrainDiagram(options: advice.options, highlighted: advice.recommended, showsExits: false)

            // Data sources are credited in Settings › Credits.
            if advice.platform.source == nil && !advice.platform.verified {
                Label("Exit positions for this platform are unverified.", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    if let recommended = advice.recommended {
                        // The full name, when the line above shortens it.
                        if wayOut(recommended.exit) != recommended.exit.name { Text(recommended.exit.name) }
                        Text(explanation(for: recommended))
                        if let walk {
                            Text(walkText(walk)).accessibilityIdentifier("exitWalk")
                        }
                        if outageHeadline(for: recommended.exit) == nil, let facilities,
                           let working = LiftStatus.match(recommended.exit, in: facilities), !working.isOutOfOrder, working.state == .active {
                            Label("\(recommended.exit.kind.displayName) working, live from \(Self.name(of: working.source))",
                                  systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                                .accessibilityIdentifier("liftWorking")
                        }
                    }
                    if let side = advice.doorSide {
                        Text(side.instruction).accessibilityIdentifier("doorSide")
                    }
                    if let others = otherExits { Text(others) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("boardingAdvice")
    }

    private var moreButton: some View {
        Button(expanded ? "Less" : "More") { withAnimation { expanded.toggle() } }
            .font(.subheadline.weight(.bold))
            .buttonStyle(.borderless)
            .accessibilityIdentifier("boardingMore")
    }

    /// "Escalator up to the U8" for a change, else the exit's own name.
    private func wayOut(_ exit: PlatformExit) -> String {
        guard case let .transfer(line) = advice.reason else { return exit.name }
        var way = exit.kind.displayName
        if exit.kind == .escalator, let direction = exit.escalatorDirection {
            way += direction == .up ? " up" : " down"
        }
        return "\(way) to the \(line)"
    }

    /// "Other exits: stairs at the rear, elevator and stairs towards the front."
    private var otherExits: String? {
        let others = advice.options.filter { $0.id != advice.recommended?.id && $0.exit.isWayOff }
        let places: [(String, ClosedRange<Double>)] = [("at the rear", 0...0.33), ("in the middle", 0.33...0.67), ("towards the front", 0.67...1)]
        var rest = others
        var parts: [String] = []
        for (place, range) in places {
            let here = rest.filter { range.contains($0.positionAlongTrain) }
            rest.removeAll { range.contains($0.positionAlongTrain) }
            let kinds = Set(here.map { $0.exit.kind.displayName.lowercased() }).sorted()
            if !kinds.isEmpty { parts.append("\(kinds.formatted(.list(type: .and))) \(place)") }
        }
        return parts.isEmpty ? nil : "Other exits: " + parts.joined(separator: ", ") + "."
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

    /// "About 1 min off the platform at your pace. From the middle of the train: 2 min."
    private func walkText(_ walk: ExitWalk) -> String {
        var text = "About \(walk.minutes) min off the platform at your pace."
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
    /// The marks of the exits under the cars.
    var showsExits = true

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
                    ForEach(Array(zip(showsExits ? options : [], places)), id: \.0.id) { option, x in
                        Image(systemName: Self.icon(for: option.exit))
                            .font(.caption2)
                            .foregroundStyle(option.id == highlighted?.id ? Color.blue : Color.secondary)
                            // No way off the platform: it only runs towards it.
                            .opacity(option.exit.isWayOff ? 1 : 0.4)
                            .position(x: CGFloat(x), y: 36)
                    }
                }
            }
            .frame(height: showsExits ? 44 : 22)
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

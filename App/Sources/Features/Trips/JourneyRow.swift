import SwiftUI
import TransitKit

/// "Step-free access not confirmed at X", or nil when the exit data shows a lift or ramp everywhere.
enum StepFreeNote {
    static func text(_ journey: Journey, database: ExitDatabase) -> String? {
        let names = database.stepFreeUnconfirmed(in: journey)
        return names.isEmpty ? nil : "Step-free access not confirmed at \(names.joined(separator: ", "))"
    }
}

/// One connection in a list: how long, when, which lines, and what to know about it.
struct JourneyRow: View {
    let journey: Journey
    var boardingHint: String?
    /// "Last train", "Night line".
    var tag: String?
    /// "You usually take this".
    var habitTag: String?
    /// "6 min walking in rain", "Dry walk".
    var rainTag: String?
    /// "6 min walking on ice or snow".
    var iceTag: String?
    /// For a connection the timetable dropped because a delay makes the change just impossible.
    var riskNote: String?
    /// With "Step-free only": where the exit data shows no lift or ramp.
    var stepFreeNote: String?
    /// The first train has gone.
    var departed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.duration(journey.duration))
                    .font(.title2.weight(.heavy))
                Spacer()
                Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            // Long journeys have many badges: they wrap to a second row instead of making the card
            // wider than the screen.
            HStack(alignment: .top, spacing: 8) {
                FlowLayout(spacing: 5) {
                    ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                        HStack(spacing: 5) {
                            if index > 0 {
                                Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                            }
                            if leg.walking {
                                Image(systemName: "figure.walk").foregroundStyle(.secondary)
                            } else {
                                LineBadge(line: leg.line, compact: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let boardingHint {
                    Text(boardingHint)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }
            }
            FlowLayout(spacing: 6) {
                if departed {
                    Text("Departed")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.gray, in: Capsule())
                        .accessibilityIdentifier("departedTag")
                }
                if let tag {
                    Text(tag)
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.indigo, in: Capsule())
                }
                if let habitTag {
                    Text(habitTag)
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.green, in: Capsule())
                        .accessibilityIdentifier("habitTag")
                }
                if let rainTag {
                    Label(rainTag, systemImage: "cloud.rain.fill")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.blue, in: Capsule())
                        .accessibilityIdentifier("rainTag")
                }
                if let iceTag {
                    Label(iceTag, systemImage: "snowflake")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(Color.cyan.opacity(0.85), in: Capsule())
                        .accessibilityIdentifier("iceTag")
                }
                Text(journey.transfers == 0 ? "Direct" : "\(journey.transfers) change\(journey.transfers == 1 ? "" : "s")")
                if journey.legs.contains(where: \.cancelled) {
                    Label("Part cancelled", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else if let delay = journey.legs.compactMap(\.departureDelay).max(), delay >= 120 {
                    Text("· delays up to \(delay / 60) min").foregroundStyle(.red)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let riskNote {
                Label(riskNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("transferRisk")
            }
            if let stepFreeNote {
                Label(stepFreeNote, systemImage: "figure.roll")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("stepFreeNote")
            }
            if !journey.stays.isEmpty {
                Label("Stops at " + journey.stays.map { "\($0.place.name) (\($0.minutes) min)" }.joined(separator: ", "),
                      systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("journeyStops")
            }
            FareLine(journey: journey)
            DisruptionNote(disruptions: journey.disruptions)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

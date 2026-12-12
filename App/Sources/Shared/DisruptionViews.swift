import SwiftUI
import TransitKit

/// Disruption notices, each with the lines it affects; tap one for the full text.
struct DisruptionPanel: View {
    let disruptions: [Disruption]
    /// Lines to draw as badges, by name; others show as text.
    var lines: [Line] = []
    var title = "Disruptions"

    var body: some View {
        if !disruptions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.orange)
                ForEach(disruptions.prefix(6)) { disruption in
                    DisruptionRow(disruption: disruption, lines: lines)
                }
                if disruptions.count > 6 {
                    Text("and \(disruptions.count - 6) more").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassPanel(cornerRadius: 22, tint: Color.orange.opacity(0.12))
            .accessibilityIdentifier("disruptions")
        }
    }
}

struct DisruptionRow: View {
    let disruption: Disruption
    var lines: [Line] = []
    @State private var expanded = false

    var body: some View {
        Button {
            if disruption.details != nil { withAnimation { expanded.toggle() } }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ForEach(disruption.lines.prefix(4), id: \.self) { name in
                        LineBadge(line: lines.first { $0.name == name } ?? Line(name: name), compact: true)
                    }
                    Text(disruption.headline)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if disruption.details != nil {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if expanded, let details = disruption.details {
                    Text(details)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A compact orange line for a ride with disruptions.
struct DisruptionNote: View {
    let disruptions: [Disruption]

    var body: some View {
        if let first = disruptions.first {
            Label(disruptions.count > 1 ? "\(first.headline) (+\(disruptions.count - 1))" : first.headline,
                  systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

import SwiftUI
import TransitKit

/// Browse and record which exit is where on each platform.
struct ExitsView: View {
    @Environment(ExitStore.self) private var store
    @State private var isAdding = false
    @State private var isExporting = false

    private var grouped: [(station: String, platforms: [PlatformExitInfo])] {
        Dictionary(grouping: store.all, by: \.stationName)
            .map { (station: $0.key, platforms: $0.value) }
            .sorted { $0.station.localizedCompare($1.station) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Record where each exit leaves a platform. Trips then tell you whether to board at the front, middle or back of the train.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let error = store.loadError {
                    Text(error).foregroundStyle(.red)
                }
                ForEach(grouped, id: \.station) { group in
                    Section(group.station) {
                        ForEach(group.platforms) { platform in
                            NavigationLink(value: platform) { PlatformRow(platform: platform) }
                                .accessibilityIdentifier("platformRow")
                        }
                    }
                }
            }
            .navigationTitle("Exits")
            .navigationDestination(for: PlatformExitInfo.self) { PlatformDetailView(platform: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAdding = true } label: { Label("Add", systemImage: "plus") }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if !store.userEntries.isEmpty {
                        ShareLink(item: store.exportUserEntries(), preview: SharePreview("Platform exits")) {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(isPresented: $isAdding) {
                NavigationStack { ExitEditorView(prefill: nil) }
            }
        }
    }
}

struct PlatformRow: View {
    let platform: PlatformExitInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ForEach(platform.lines, id: \.self) { name in
                    LineBadge(line: Line(name: name, product: product(for: name)), compact: true)
                }
                Text("\(platform.exits.count) exits").foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if platform.userContributed {
                    Label("Yours", systemImage: "person.fill").foregroundStyle(.blue)
                }
                if !platform.verified && !platform.userContributed {
                    Label("Unverified", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
            }
            .font(.caption)
        }
    }
}

func product(for lineName: String) -> Product? {
    let name = lineName.uppercased()
    if name.hasPrefix("U") { return .subway }
    if name.hasPrefix("S") { return .suburban }
    if name.hasPrefix("RE") || name.hasPrefix("RB") { return .regional }
    return nil
}

struct PlatformDetailView: View {
    let platform: PlatformExitInfo
    @Environment(ExitStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach([true, false], id: \.self) { towards in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(towards ? "Towards \(platform.towardsStopName)" : "Away from \(platform.towardsStopName)")
                            .font(.subheadline.bold())
                        TrainDiagram(options: BoardingAdvisor.options(for: platform, towardsReference: towards))
                        ForEach(BoardingAdvisor.options(for: platform, towardsReference: towards)) { option in
                            HStack {
                                Text(option.exit.name)
                                Spacer()
                                Text(option.section.displayName)
                                    .bold()
                                    .foregroundStyle(Color.accentColor)
                            }
                            .font(.footnote)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Where to board")
            }

            Section("Exits") {
                ForEach(platform.exits) { exit in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exit.name).bold()
                        Text("\(exit.kind.displayName) · \(Int(exit.position * 100))% towards \(platform.towardsStopName)")
                            .font(.caption).foregroundStyle(.secondary)
                        if !exit.leadsTo.isEmpty {
                            Text("To \(exit.leadsTo.joined(separator: ", "))").font(.caption)
                        }
                        if !exit.transfers.isEmpty {
                            Text("Transfer to \(exit.transfers.joined(separator: ", "))").font(.caption)
                        }
                    }
                }
            }

            if let notes = platform.notes {
                Section("Notes") { Text(notes).font(.footnote) }
            }

            if platform.userContributed {
                Section {
                    NavigationLink("Edit") { ExitEditorView(prefill: nil, editing: platform) }
                    Button("Delete", role: .destructive) {
                        store.delete(platform)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("\(platform.lines.joined(separator: ", ")) · \(platform.stationName)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

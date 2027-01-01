import SwiftUI
import TransitKit

/// Browse and record which exit is where on each platform.
struct ExitsView: View {
    @Environment(ExitStore.self) private var store
    @State private var isAdding = false
    @State private var isExporting = false
    @State private var query = ""

    private var filtered: [PlatformExitInfo] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.all }
        return store.all.filter { platform in
            platform.stationName.localizedCaseInsensitiveContains(q)
                || platform.lines.contains { $0.caseInsensitiveCompare(q) == .orderedSame }
        }
    }

    private var grouped: [(station: String, platforms: [PlatformExitInfo])] {
        Dictionary(grouping: filtered, by: \.stationName)
            .map { (station: $0.key, platforms: $0.value) }
            .sorted { $0.station.localizedCompare($1.station) == .orderedAscending }
    }

    /// What tells a platform from another of the same lines at this station; nil when nothing else is like it.
    private static func detail(of platform: PlatformExitInfo, among all: [PlatformExitInfo]) -> String? {
        let alike = all.filter { $0.lines == platform.lines }
        guard alike.count > 1 else { return nil }
        func text(_ platform: PlatformExitInfo) -> String { "Towards \(platform.towardsLabel)" }
        let same = alike.filter { text($0) == text(platform) }
        guard same.count > 1, let number = same.firstIndex(where: { $0.id == platform.id }) else { return text(platform) }
        return "\(text(platform)) · platform \(number + 1) of \(same.count)"
    }

    var body: some View {
        List {
            Section {
                Text("Where each exit leaves the platform, for \(store.bundled.count) platforms. Trips use it to tell you whether to board at the front, middle or back. Correct a platform or add your own with +.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            OSMFixSuggestions()
            if let error = store.loadError {
                Text(error).foregroundStyle(.red)
            }
            ForEach(grouped, id: \.station) { group in
                Section(group.station) {
                    ForEach(group.platforms) { platform in
                        // A direct link: a value link needs a separate destination registration, and the
                        // detail was seen to close again right after opening.
                        NavigationLink {
                            PlatformDetailView(platform: platform)
                        } label: {
                            PlatformRow(platform: platform, detail: Self.detail(of: platform, among: group.platforms))
                        }
                        .accessibilityIdentifier("platformRow")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let attribution = store.attribution {
                Text(attribution)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.bar)
                    .accessibilityIdentifier("exitAttribution")
            }
        }
        .searchable(text: $query, prompt: "Station or line")
        .navigationTitle("Exits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAdding = true } label: { Label("Add", systemImage: "plus") }
            }
            ToolbarItem(placement: .topBarTrailing) {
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

struct PlatformRow: View {
    let platform: PlatformExitInfo
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                ForEach(platform.lines, id: \.self) { name in
                    LineBadge(line: Line(name: name, product: product(for: name)), compact: true)
                }
                Text("\(platform.exits.count) exit\(platform.exits.count == 1 ? "" : "s")").foregroundStyle(.secondary)
            }
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if platform.userContributed {
                    Label("Yours", systemImage: "person.fill").foregroundStyle(.blue)
                }
                if !platform.userContributed {
                    if let source = platform.source {
                        Label(source, systemImage: "map").foregroundStyle(.secondary)
                    } else if !platform.verified {
                        Label("Unverified", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    }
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
    private let opened: PlatformExitInfo
    @Environment(ExitStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    init(platform: PlatformExitInfo) { opened = platform }

    /// Exits of the same name are numbered along the platform, so they can be told apart.
    private static func name(of exit: PlatformExit, on platform: PlatformExitInfo) -> String {
        let alike = platform.exits.filter { $0.name == exit.name }.sorted { $0.position < $1.position }
        guard alike.count > 1, let number = alike.firstIndex(where: { $0.id == exit.id }) else { return exit.name }
        return "\(exit.name) (\(number + 1))"
    }

    /// As it is now: it may have been edited from here.
    private var platform: PlatformExitInfo { store.platform(id: opened.id) ?? opened }

    var body: some View {
        let platform = self.platform
        List {
            Section {
                ForEach([true, false], id: \.self) { towards in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(towards ? "Towards \(platform.towardsLabel)" : "Away from \(platform.towardsLabel)")
                            .font(.subheadline.bold())
                        TrainDiagram(options: BoardingAdvisor.options(for: platform, towardsReference: towards))
                        ForEach(BoardingAdvisor.options(for: platform, towardsReference: towards)) { option in
                            HStack {
                                Text(Self.name(of: option.exit, on: platform))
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
                        Text(Self.name(of: exit, on: platform)).bold()
                        Text("\(exit.kind.displayName) · \(Int(exit.position * 100))% towards \(platform.towardsLabel)")
                            .font(.caption).foregroundStyle(.secondary)
                        if exit.escalator == .arriving {
                            Text("The escalator only runs \(exit.escalatorDirection.map { "\($0.rawValue), " } ?? "")to the platform.").font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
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

            if let source = platform.source {
                Section("Source") {
                    Text(source).font(.footnote)
                    if !platform.userContributed {
                        NavigationLink("Correct this platform") { ExitEditorView(prefill: nil, editing: platform) }
                    }
                }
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

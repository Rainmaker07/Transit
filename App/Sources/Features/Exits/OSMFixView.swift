import SwiftUI
import TransitKit
import UIKit

/// Suggests a fix to OpenStreetMap for a platform the user corrected several times: a note with
/// what they found, copied to paste into openstreetmap.org. Nothing is sent without the user.
struct OSMFixView: View {
    let platform: PlatformExitInfo
    let corrections: ExitCorrections
    @Environment(ExitStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("You corrected the exits at \(platform.stationName) \(corrections.count) times. The exit data comes from OpenStreetMap, so a note there lets mappers fix it for everyone.")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 180)
                        .font(.callout)
                        .accessibilityIdentifier("osmNoteText")
                } header: {
                    Text("Your note")
                } footer: {
                    Text("Check it and change what you like. Flink copies it; on openstreetmap.org, paste it into the new note at the station and add it. You don't need an account.")
                }
                Section {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                        openURL(OSMFix.noteURL(at: platform.center ?? platform.exits.first?.coordinate))
                    } label: {
                        Label("Copy and open OpenStreetMap", systemImage: "map")
                    }
                    .accessibilityIdentifier("osmOpen")
                    if copied {
                        Button {
                            store.markFixHandled(platformId: platform.id)
                            dismiss()
                        } label: {
                            Label("I added the note", systemImage: "checkmark.circle")
                        }
                    }
                    Button("Don't suggest this again", role: .destructive) {
                        store.markFixHandled(platformId: platform.id)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Suggest a fix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .onAppear {
                if text.isEmpty { text = OSMFix.noteText(platform: platform, notes: corrections.notes) }
            }
        }
    }
}

/// "Help fix OpenStreetMap" rows for platforms the user corrected several times.
struct OSMFixSuggestions: View {
    @Environment(ExitStore.self) private var store
    @State private var open: PlatformExitInfo?

    var body: some View {
        let suggestions = store.fixSuggestions
        if !suggestions.isEmpty {
            Section {
                ForEach(suggestions, id: \.platform.id) { item in
                    Button { open = item.platform } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Suggest a fix for \(item.platform.stationName)")
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(item.platform.lines.joined(separator: ", ")) · you corrected it \(item.corrections.count) times")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } icon: {
                            Image(systemName: "map.fill").foregroundStyle(.green)
                        }
                    }
                    .accessibilityIdentifier("osmFixSuggestion")
                }
            } header: {
                Text("Help fix OpenStreetMap")
            }
            .sheet(item: $open) { platform in
                if let corrections = store.corrections[platform.id] {
                    OSMFixView(platform: platform, corrections: corrections)
                }
            }
        }
    }
}

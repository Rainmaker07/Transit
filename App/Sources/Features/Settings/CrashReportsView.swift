import SwiftUI

/// Crash and freeze reports that iOS collected for Flink. They stay on the phone; share one to send it to the developer.
struct CrashReportsView: View {
    @State private var entries: [CrashReports.Entry] = []

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView("No crashes",
                                       systemImage: "checkmark.seal",
                                       description: Text("If Flink ever crashes or freezes, iOS hands the report to the app the next time it opens, and it shows up here a day or so later."))
            } else {
                Section {
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title)
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ShareLink(item: CrashReports.shared.file(for: entry)) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { CrashReports.shared.delete(entries[index]) }
                        reload()
                    }
                } footer: {
                    Text("Reports hold the technical state of the app when it went wrong: which code was running, the iOS version and the phone model. They hold no trips, places or names. Nothing is sent unless you share one.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle("Crash reports")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
    }

    private func reload() {
        entries = CrashReports.shared.entries()
    }
}

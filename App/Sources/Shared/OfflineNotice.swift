import Observation
import SwiftUI
import TransitKit

/// Set while saved results are shown because there is no connection.
@MainActor
@Observable
final class OfflineNotice {
    static let shared = OfflineNotice()
    private(set) var savedAt: Date?

    func connect() {
        OfflineCache.shared.onServed { date in
            Task { @MainActor in
                // Every answer reports here; only a change may redraw the banner.
                if OfflineNotice.shared.savedAt != date { OfflineNotice.shared.savedAt = date }
            }
        }
    }
}

struct OfflineBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var notice = OfflineNotice.shared

    var body: some View {
        if let date = notice.savedAt {
            Label("Can't reach the timetable · showing results saved \(date.formatted(.relative(presentation: .named)))",
                  systemImage: "wifi.slash")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .glassCapsule(tint: Color.orange.opacity(0.35))
                .padding(.top, 4)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("offlineBanner")
        }
    }
}

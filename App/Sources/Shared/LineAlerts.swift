import Foundation
import Observation
import SwiftUI
import TransitKit
import UserNotifications

/// Watches the lines the user rides most for disruption notices: shown on Today, and a
/// notification for each new one.
@MainActor
@Observable
final class LineAlerts {
    static let shared = LineAlerts()
    static let settingKey = "lineDisruptionAlerts"
    static var enabled: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }
    private static let seenKey = "lineDisruptionsSeenIds"
    /// Earlier versions remembered headlines only.
    private static let oldSeenKey = "lineDisruptionsSeen"

    private(set) var lines: [UsualLine] = []
    private(set) var disruptions: [Disruption] = []
    @ObservationIgnored private var lastCheck: Date?

    /// Looks again when the last look is more than 15 minutes old.
    func check(client: BVGClient, trips: [TakenTrip], force: Bool = false) async {
        guard Self.enabled else { lines = []; disruptions = []; return }
        if !force, let lastCheck, Date.now.timeIntervalSince(lastCheck) < 15 * 60 { return }
        lastCheck = .now
        lines = UsualLines.find(in: trips)
        guard !lines.isEmpty else { disruptions = []; return }
        var found: [Disruption] = []
        var unreachable = Set<String>()
        let boards = lines.map { line in
            (line: line, load: Task { try? await client.departures(stopId: line.stopId, duration: 120, remarks: true) })
        }
        for (line, load) in boards {
            guard let departures = await load.value else {
                unreachable.insert(line.name.uppercased())
                continue
            }
            let ofLine = departures.filter { ($0.line?.name ?? "").replacingOccurrences(of: " ", with: "").uppercased() == line.name.uppercased() }
            for notice in Disruption.collect(ofLine.map { ($0.line, $0.remarks) }) where !found.contains(where: { $0.id == notice.id }) {
                found.append(notice)
            }
        }
        if !unreachable.isEmpty {
            // What was known about lines that couldn't be asked stays, and they are asked again soon.
            for notice in disruptions where notice.lines.contains(where: { unreachable.contains($0.uppercased()) })
                && !found.contains(where: { $0.id == notice.id }) { found.append(notice) }
            lastCheck = Date.now.addingTimeInterval(-13 * 60)
        }
        disruptions = UsualLines.relevant(found, to: lines)
        await notifyNew()
    }

    private static func seenId(_ notice: Disruption) -> String { SyncEngine.fingerprint(Data(notice.id.utf8)) }

    private func notifyNew() async {
        // In the order they were seen, so that the oldest are the ones forgotten.
        var seen = UserDefaults.standard.stringArray(forKey: Self.seenKey) ?? []
        if let headlines = UserDefaults.standard.stringArray(forKey: Self.oldSeenKey) {
            // Once, so that an update doesn't tell everything again.
            seen += disruptions.filter { headlines.contains($0.headline) }.map(Self.seenId)
            UserDefaults.standard.removeObject(forKey: Self.oldSeenKey)
            UserDefaults.standard.set(seen, forKey: Self.seenKey)
        }
        let fresh = disruptions.filter { !seen.contains(Self.seenId($0)) }
        guard !fresh.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let allowed = await center.notificationSettings().authorizationStatus == .authorized
        for notice in fresh.prefix(3) where allowed {
            let content = UNMutableNotificationContent()
            content.title = "\(notice.lines.joined(separator: ", ")): \(notice.headline)"
            content.body = notice.details ?? "A disruption on a line you often take."
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "line-\(Self.seenId(notice))", content: content, trigger: nil))
        }
        seen += fresh.map(Self.seenId)
        UserDefaults.standard.set(Array(seen.suffix(200)), forKey: Self.seenKey)
    }
}

/// On Today: disruption notices on the lines the user rides most.
struct UsualLineDisruptions: View {
    private let alerts = LineAlerts.shared

    var body: some View {
        if !alerts.disruptions.isEmpty {
            DisruptionPanel(disruptions: alerts.disruptions,
                            lines: alerts.lines.map { Line(name: $0.name, product: $0.product) },
                            title: "On lines you often take")
        }
    }
}

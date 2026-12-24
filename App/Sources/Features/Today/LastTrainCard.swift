import SwiftUI
import TransitKit
import UserNotifications

/// In the evening: the last connection home before only night buses run, and a reminder before it.
struct LastTrainCard: View {
    let from: Place
    let home: Place
    var refreshTick = 0

    @Environment(\.bvgClient) private var client
    @Environment(WalkingStore.self) private var walking
    @Environment(AppRouter.self) private var router
    @AppStorage("lastTrainReminder") private var reminderOn = true
    @AppStorage("vbbOnly") private var vbbOnly = true
    @State private var found: LastTrain?

    var body: some View {
        VStack(spacing: 0) {
        if let found {
            Button { router.plan(from: from, to: home) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "moon.stars.fill")
                        .font(.title2)
                        .foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 4) {
                        if let last = found.last, let departs = last.departure {
                            Text("Last train home \(Format.relative(departs) == "now" ? "now" : "at \(Format.time(departs))")")
                                .font(.headline)
                            HStack(spacing: 4) {
                                ForEach(Array(last.transitLegs.enumerated()), id: \.offset) { _, leg in
                                    LineBadge(line: leg.line, compact: true)
                                }
                                Text("from \(last.transitLegs.first?.origin.name ?? "")").font(.caption).fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text("The last train home has gone").font(.headline)
                        }
                        Text(nightText(found.night))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.primary)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(cornerRadius: 28, tint: Color.indigo.opacity(0.15))
                .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lastTrainCard")
        }
        }
        .task(id: "\(from.id)@\(spot)#\(refreshTick)") { await load() }
    }

    /// Where the search starts, to about 200 metres: walking on doesn't ask the timetable at every step.
    private var spot: String {
        guard let point = from.coordinate else { return "" }
        return "\(Int((point.latitude * 500).rounded())),\(Int((point.longitude * 300).rounded()))"
    }

    static func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["lastTrain"])
    }

    private func nightText(_ night: Journey) -> String {
        let lines = night.transitLegs.compactMap { $0.line?.name }.joined(separator: " › ")
        return "Then night lines: \(lines) at \(Format.time(night.departure)), home \(Format.time(night.arrival))."
    }

    private func load() async {
        guard LastTrain.isEvening(.now) else {
            found = nil
            return
        }
        guard let response = try? await client.journeys(from: from, to: home, results: 8,
                                                        excluding: vbbOnly ? [.express] : [],
                                                        walkingSpeed: walking.speed,
                                                        maxWalkToStop: walking.maxWalkToStop) else { return }
        found = LastTrain.find(in: response.journeys)
        await scheduleReminder()
    }

    /// A notification 15 minutes before the last train, when notifications are already allowed.
    private func scheduleReminder() async {
        let center = UNUserNotificationCenter.current()
        Self.cancelReminder()
        guard reminderOn, let alert = found?.reminder(minutes: 15, destination: "Home"),
              alert.fireDate > .now,
              await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.fireDate.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
    }
}

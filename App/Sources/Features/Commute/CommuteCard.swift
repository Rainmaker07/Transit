import SwiftUI
import TransitKit

enum CommuteText {
    /// "Mon–Fri · leave 07:40" or "Mon, Wed · arrive by 09:00".
    static func schedule(_ plan: CommutePlan) -> String {
        if plan.followsCalendar {
            let margin = plan.bufferMinutes.map { $0 > 0 ? " (\($0) min margin)" : "" } ?? ""
            return (plan.calendarEdge == .end ? "After each shift ends" : "Before each shift starts") + margin
        }
        let order = [2, 3, 4, 5, 6, 7, 1]
        let symbols = Calendar.current.shortWeekdaySymbols
        let days = order.filter(plan.weekdays.contains)
        let dayText: String
        if days == [2, 3, 4, 5, 6] {
            dayText = "\(symbols[1])–\(symbols[5])"
        } else if days.count == 7 {
            dayText = "Every day"
        } else if days.isEmpty {
            dayText = "Extra days only"
        } else {
            dayText = days.map { symbols[$0 - 1] }.joined(separator: ", ")
        }
        let time = plan.effectiveTiming == .leaveAt ? "leave \(plan.time.label)" : "arrive by \(plan.time.label)"
        return "\(dayText) · \(time)"
    }
}

/// On Today: the next scheduled trip, when to leave, and whether anything is wrong.
struct CommuteCard: View {
    @Environment(CommuteStore.self) private var store
    @Environment(\.bvgClient) private var client
    @Environment(WalkingStore.self) private var walking
    @Environment(PlannerStore.self) private var planner

    var body: some View {
        // Nothing due in the next 24 hours: no tile.
        if let next = store.next, next.due.timeIntervalSinceNow < 24 * 3600 {
            let status = store.statuses[next.plan.id]
            Group {
                if let journey = status?.journey {
                    // The whole tile opens the connection, not only the words in it.
                    NavigationLink {
                        JourneyDetailView(journey: journey)
                    } label: {
                        card(next: next, status: status)
                            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    card(next: next, status: status)
                }
            }
            .accessibilityIdentifier("commuteCard")
            .task { await store.checkIfStale(client: client, speed: walking.speed) }
        }
    }

    private func card(next: (plan: CommutePlan, due: Date), status: CommuteStore.Status?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(next.plan.name.uppercased(), systemImage: "briefcase.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(dayLabel(next.due)).font(.footnote).foregroundStyle(.secondary)
            }
            if let journey = status?.journey {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Leave \(Format.time(journey.departure))")
                            .font(.title2.weight(.heavy))
                            .monospacedDigit()
                        Spacer()
                        Text(statusText(status))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(statusColor(status))
                    }
                    HStack(spacing: 4) {
                        ForEach(Array(journey.transitLegs.enumerated()), id: \.offset) { _, leg in
                            LineBadge(line: leg.line, compact: true)
                        }
                        Text("arrive \(Format.time(journey.arrival))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    ForEach(status?.alerts ?? [], id: \.self) { alert in
                        Label(alert.title, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(alert.kind == .cancelled ? .red : .orange)
                            .multilineTextAlignment(.leading)
                    }
                }
                if let event = event(for: next) {
                    eventLine(event)
                }
            } else if let error = status?.error {
                Text(error).font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack {
                    Text(CommuteText.schedule(next.plan)).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    if store.isChecking { ProgressView() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassPanel(cornerRadius: 26)
    }

    /// The shift or event this trip is for: the one of its label whose start or end the trip is timed to.
    private func event(for next: (plan: CommutePlan, due: Date)) -> PlannedEvent? {
        let plan = next.plan
        return planner.upcoming
            .filter { $0.labelID == plan.calendarLabelID && !$0.allDay }
            .min { abs(edge($0, plan).timeIntervalSince(next.due)) < abs(edge($1, plan).timeIntervalSince(next.due)) }
            .flatMap { abs(edge($0, plan).timeIntervalSince(next.due)) < 6 * 3600 ? $0 : nil }
    }

    private func edge(_ event: PlannedEvent, _ plan: CommutePlan) -> Date {
        plan.calendarEdge == .end ? event.end : event.start
    }

    private func eventLine(_ event: PlannedEvent) -> some View {
        let label = planner.label(event.labelID)
        return VStack(alignment: .leading, spacing: 1) {
            Text("\(event.title.isEmpty ? label.name : event.title) · "
                 + event.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                 + " to " + event.end.formatted(.dateTime.hour().minute()))
                .font(.caption).foregroundStyle(.secondary)
            if let place = event.place {
                Text(place.name).font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func dayLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today \(TimeOfDay(date).label)" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow \(TimeOfDay(date).label)" }
        return date.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    private func statusText(_ status: CommuteStore.Status?) -> String {
        guard let status else { return "" }
        if status.journey?.legs.contains(where: \.cancelled) == true { return "Cancelled" }
        if status.alerts.contains(where: { $0.kind == .cancelled }) { return "Other train" }
        let delay = (status.journey?.transitLegs.compactMap { $0.departureDelay }.max() ?? 0) / 60
        if delay >= 3 { return "+\(delay) min" }
        if !status.alerts.isEmpty { return "Check" }
        return "On time"
    }

    private func statusColor(_ status: CommuteStore.Status?) -> Color {
        switch statusText(status) {
        case "On time": return .green
        case "Cancelled": return .red
        default: return .orange
        }
    }
}

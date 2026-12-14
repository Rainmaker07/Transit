import SwiftUI
import TransitKit

/// A week of shifts and plans on an hour grid, one column per day.
struct CalendarWeekView: View {
    @Environment(PlannerStore.self) private var planner
    @Binding var week: Date
    @Binding var selected: Date
    let onEdit: (PlannedEvent) -> Void

    private let hourHeight: CGFloat = 30
    private let timeColumn: CGFloat = 30
    private var cal: Calendar { .current }

    private var days: [Date] {
        (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week) }
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            dayHeaders
            allDayRow
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 2) {
                        hourLabels
                        ForEach(days, id: \.self) { day in column(day) }
                    }
                    .padding(.vertical, 6)
                }
                .frame(height: 430)
                .onAppear { proxy.scrollTo(6, anchor: .top) }
                .onChange(of: week) { _, _ in proxy.scrollTo(6, anchor: .top) }
            }
        }
        .padding(10)
        .glassPanel()
    }

    private var header: some View {
        HStack {
            Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("Previous week")
            Spacer()
            VStack(spacing: 2) {
                Text(rangeText).font(.headline)
                let hours = PlannedEvents.hours(planner.events, labelID: EventLabel.work.id, from: week,
                                                to: cal.date(byAdding: .day, value: 7, to: week) ?? week)
                if hours > 0 {
                    Text("\(hours.formatted(.number.precision(.fractionLength(0...1)))) h of work")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel("Next week")
        }
    }

    private var rangeText: String {
        guard let last = days.last, let first = days.first else { return "" }
        return "\(first.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated).year()))"
    }

    private func move(_ weeks: Int) {
        week = cal.date(byAdding: .weekOfYear, value: weeks, to: week) ?? week
    }

    private var dayHeaders: some View {
        HStack(spacing: 2) {
            Color.clear.frame(width: timeColumn, height: 1)
            ForEach(days, id: \.self) { day in
                let isSelected = cal.isDate(day, inSameDayAs: selected)
                Button { selected = day } label: {
                    VStack(spacing: 1) {
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(.secondary)
                        Text("\(cal.component(.day, from: day))")
                            .font(.subheadline.weight(cal.isDateInToday(day) ? .heavy : .semibold))
                            .foregroundStyle(isSelected ? Color.white : (cal.isDateInToday(day) ? Color.accentColor : Color.primary))
                            .frame(width: 30, height: 30)
                            .background(isSelected ? Color.accentColor : .clear, in: Circle())
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
            }
        }
    }

    @ViewBuilder private var allDayRow: some View {
        let any = days.contains { day in planner.events(on: day).contains(where: \.allDay) }
        if any {
            HStack(spacing: 2) {
                Text("all day").font(.system(size: 8)).foregroundStyle(.secondary).frame(width: timeColumn)
                ForEach(days, id: \.self) { day in
                    VStack(spacing: 2) {
                        ForEach(planner.events(on: day).filter(\.allDay)) { event in
                            let label = planner.label(event.labelID)
                            Button { onEdit(event) } label: {
                                Image(systemName: label.symbol).font(.caption2).foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, minHeight: 18)
                                    .background(label.color, in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(event.title.isEmpty ? label.name : event.title)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var hourLabels: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(String(format: "%02d", hour))
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: timeColumn, height: hourHeight, alignment: .topTrailing)
                    .id(hour)
            }
        }
    }

    private func column(_ day: Date) -> some View {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
        return ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Rectangle().fill(Color.secondary.opacity(0.12)).frame(height: 0.5)
                        .frame(height: hourHeight, alignment: .top)
                }
            }
            if cal.isDateInToday(day) {
                Rectangle().fill(Color.red).frame(height: 1.5)
                    .offset(y: CGFloat(Date.now.timeIntervalSince(start) / 3600) * hourHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            ForEach(planner.events(on: day).filter { !$0.allDay }) { event in
                let from = max(event.start, start)
                let to = min(event.end, end)
                let top = CGFloat(from.timeIntervalSince(start) / 3600) * hourHeight
                let height = max(18, CGFloat(to.timeIntervalSince(from) / 3600) * hourHeight - 1)
                block(event, height: height)
                    .offset(y: top)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: hourHeight * 24)
        .background(cal.isDate(day, inSameDayAs: selected) ? Color.accentColor.opacity(0.06) : .clear)
    }

    private func block(_ event: PlannedEvent, height: CGFloat) -> some View {
        let label = planner.label(event.labelID)
        return Button { onEdit(event) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Image(systemName: label.symbol).font(.system(size: 9))
                if height >= 44 {
                    Text(event.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()))
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(3)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: height, alignment: .topLeading)
            .background(label.color.opacity(0.9), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(event.title.isEmpty ? label.name : event.title), \(event.start.formatted(date: .omitted, time: .shortened)) to \(event.end.formatted(date: .omitted, time: .shortened))")
    }
}

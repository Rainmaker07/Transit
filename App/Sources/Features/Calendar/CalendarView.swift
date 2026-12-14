import SwiftUI
import TransitKit

/// A month calendar for shifts and other plans.
struct CalendarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlannerStore.self) private var planner
    @Environment(AppRouter.self) private var router
    @Environment(LocationProvider.self) private var location
    @Environment(SavedPlaces.self) private var saved

    @State private var month = Calendar.current.startOfMonth(for: .now)
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var editing: PlannedEvent?
    @State private var addingShifts = false
    @State private var managing = false
    @AppStorage("calendarWeekView") private var weekView = false
    @State private var week = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? Calendar.current.startOfDay(for: .now)

    private var cal: Calendar { .current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("View", selection: $weekView) {
                        Text("Month").tag(false)
                        Text("Week").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 8)
                    .accessibilityIdentifier("calendarViewPicker")
                    if weekView {
                        CalendarWeekView(week: $week, selected: $selected) { editing = $0 }
                    } else {
                        monthHeader
                        grid
                    }
                    dayList
                    summary
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(GlassBackdrop())
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { addingShifts = true } label: { Label("Add shifts", systemImage: "briefcase") }
                            .accessibilityIdentifier("addShifts")
                        Button { editing = newEvent() } label: { Label("Add event", systemImage: "plus") }
                            .accessibilityIdentifier("addEvent")
                        Button { managing = true } label: { Label("Labels and shifts", systemImage: "tag") }
                    } label: { Image(systemName: "plus") }
                        .accessibilityIdentifier("calendarAdd")
                }
            }
            .sheet(item: $editing) { event in EventEditorView(event: event) }
            .sheet(isPresented: $addingShifts) { ShiftBatchView(start: selected) }
            .sheet(isPresented: $managing) { LabelsAndShiftsView() }
        }
    }

    private func newEvent() -> PlannedEvent {
        let start = cal.date(bySettingHour: 12, minute: 0, second: 0, of: selected) ?? selected
        return PlannedEvent(title: "", start: start, end: start.addingTimeInterval(3600))
    }

    private var monthHeader: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("Previous month")
            Spacer()
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel("Next month")
        }
        .padding(.top, 8)
    }

    private func shift(_ by: Int) {
        month = cal.date(byAdding: .month, value: by, to: month) ?? month
    }

    private var days: [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let first = cal.component(.weekday, from: month)
        let lead = (first - cal.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + range.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    private var grid: some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let symbols = cal.veryShortWeekdaySymbols
        let order = (0..<7).map { symbols[(cal.firstWeekday - 1 + $0) % 7] }
        return VStack(spacing: 6) {
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(Array(order.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day { cell(day) } else { Color.clear.frame(height: 52) }
                }
            }
        }
        .padding(10)
        .glassPanel()
    }

    private func cell(_ day: Date) -> some View {
        let isSelected = cal.isDate(day, inSameDayAs: selected)
        let isToday = cal.isDateInToday(day)
        let dots = Array(Set(planner.events(on: day).map(\.labelID))).sorted().prefix(4)
        return Button { selected = day } label: {
            VStack(spacing: 4) {
                Text("\(cal.component(.day, from: day))")
                    .font(.subheadline.weight(isToday ? .bold : .regular))
                    .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))
                HStack(spacing: 2) {
                    ForEach(Array(dots), id: \.self) { id in
                        Circle().fill(isSelected ? Color.white : planner.label(id).color).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 6)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isSelected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
    }

    private var dayList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(selected.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.headline)
            let list = planner.events(on: selected)
            if list.isEmpty {
                Text("Nothing planned. Use + to add a shift or an event.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(list) { event in
                EventRow(event: event, onPlan: planTrip)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = event }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassPanel()
    }

    private func planTrip(_ event: PlannedEvent) {
        guard let place = event.place else { return }
        if let here = location.coordinate {
            router.plan(from: .currentLocation(here), to: place)
        } else if let home = saved.home {
            router.plan(from: home, to: place)
        } else { return }
        dismiss()
    }

    private var summary: some View {
        let from = month
        let to = cal.date(byAdding: .month, value: 1, to: month) ?? month
        let hours = PlannedEvents.hours(planner.events, labelID: EventLabel.work.id, from: from, to: to)
        let shifts = planner.events.filter { $0.labelID == EventLabel.work.id && $0.start >= from && $0.start < to }.count
        return Group {
            if shifts > 0 {
                Text("This month: \(shifts) shifts, \(hours.formatted(.number.precision(.fractionLength(0...1)))) hours of work")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct EventRow: View {
    @Environment(PlannerStore.self) private var planner
    let event: PlannedEvent
    var onPlan: ((PlannedEvent) -> Void)?

    var body: some View {
        let label = planner.label(event.labelID)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: label.symbol)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(label.color, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title.isEmpty ? label.name : event.title).font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(timeText).font(.subheadline).foregroundStyle(.secondary)
                if let place = event.place {
                    Text(place.name).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !event.note.isEmpty {
                    Text(event.note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if event.place != nil, let onPlan {
                Button { onPlan(event) } label: { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").frame(width: 44, height: 44) }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .accessibilityLabel("Plan a trip there")
            }
        }
    }

    private var timeText: String {
        if event.allDay { return "All day" }
        let t = Date.FormatStyle(date: .omitted, time: .shortened)
        let sameDay = Calendar.current.isDate(event.start, inSameDayAs: event.end)
        return sameDay ? "\(event.start.formatted(t)) to \(event.end.formatted(t))"
            : "\(event.start.formatted(.dateTime.day().month().hour().minute())) to \(event.end.formatted(.dateTime.day().month().hour().minute()))"
    }
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? date
    }
}

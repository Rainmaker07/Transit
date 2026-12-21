import SwiftUI
import TransitKit

/// Adds or edits one planned event.
struct EventEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlannerStore.self) private var planner
    @State var event: PlannedEvent
    @State private var choosingPlace = false
    private var isNew: Bool { !planner.events.contains { $0.id == event.id } }

    init(event: PlannedEvent) {
        _event = State(initialValue: event)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $event.title, axis: .vertical)
                        .accessibilityIdentifier("eventTitle")
                    LabelPicker(selection: $event.labelID)
                }
                Section {
                    Toggle("All day", isOn: $event.allDay)
                    DatePicker("Starts", selection: $event.start, displayedComponents: event.allDay ? .date : [.date, .hourAndMinute])
                        .onChange(of: event.start) { old, new in
                            let length = event.end.timeIntervalSince(old)
                            event.end = new.addingTimeInterval(max(length, 0))
                            // The usual leave time moves with the start.
                            if let leave = event.leaveAt { event.leaveAt = leave.addingTimeInterval(new.timeIntervalSince(old)) }
                        }
                    DatePicker("Ends", selection: $event.end, in: event.start..., displayedComponents: event.allDay ? .date : [.date, .hourAndMinute])
                }
                if !event.allDay {
                    Section {
                        Toggle("I usually leave at a set time", isOn: Binding(
                            get: { event.leaveAt != nil },
                            set: { event.leaveAt = $0 ? event.start.addingTimeInterval(-30 * 60) : nil }))
                        .accessibilityIdentifier("leaveToggle")
                        if let leave = event.leaveAt {
                            DatePicker("Leave", selection: Binding(get: { leave }, set: { event.leaveAt = $0 }),
                                       in: ...event.start, displayedComponents: [.date, .hourAndMinute])
                        }
                    } footer: {
                        Text("A commute trip that follows the calendar leaves then, instead of arriving a margin before the start.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section("Place") {
                    Button { choosingPlace = true } label: {
                        Label(event.place?.name ?? "Add a place", systemImage: "mappin.and.ellipse")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if event.place != nil {
                        Button("Remove place", role: .destructive) { event.place = nil }
                    }
                }
                Section("Note") {
                    TextField("Note", text: $event.note, axis: .vertical)
                }
                if !isNew {
                    Section {
                        Button("Delete", role: .destructive) { planner.delete(event); dismiss() }
                    }
                }
            }
            .navigationTitle(isNew ? "New event" : "Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { planner.save(event); dismiss() }
                        .accessibilityIdentifier("saveEvent")
                }
            }
            .sheet(isPresented: $choosingPlace) {
                PlaceSearchView(title: "Place", offerCurrentLocation: false) { event.place = $0 }
            }
        }
    }
}

/// Chooses a label from the presets and the user's own.
struct LabelPicker: View {
    @Environment(PlannerStore.self) private var planner
    @Binding var selection: String

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(planner.labels) { label in
                Button { selection = label.id } label: {
                    Label(label.name, systemImage: label.symbol)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(selection == label.id ? Color.white : label.color)
                        .background(selection == label.id ? label.color : label.color.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Adds the same shift on several days at once.
struct ShiftBatchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlannerStore.self) private var planner
    @State private var templateID: UUID?
    @State private var custom = false
    @State private var customStart = TimeOfDay(hour: 9, minute: 0)
    @State private var customEnd = TimeOfDay(hour: 17, minute: 0)
    @State private var customLeave: TimeOfDay?
    @State private var picked: Set<DateComponents> = []
    @State private var place: Place?
    @State private var choosingPlace = false
    let start: Date

    init(start: Date) {
        self.start = start
        _picked = State(initialValue: [Calendar.current.dateComponents([.calendar, .era, .year, .month, .day], from: start)])
    }

    private var chosenTemplate: ShiftTemplate? {
        if custom { return ShiftTemplate(name: "Shift", start: customStart, end: customEnd, leave: customLeave) }
        return planner.templates.first { $0.id == templateID } ?? planner.templates.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Shift") {
                    ForEach(planner.templates) { t in
                        Button {
                            templateID = t.id; custom = false
                        } label: {
                            HStack {
                                Text("\(t.name)  \(t.start.label) to \(t.end.label)\(t.endsNextDay ? " (next day)" : "")\(t.leave.map { ", leave \($0.label)" } ?? "")")
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                if !custom, chosenTemplate?.id == t.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    Button {
                        custom = true
                    } label: {
                        HStack {
                            Text("Other hours").foregroundStyle(.primary)
                            Spacer()
                            if custom { Image(systemName: "checkmark") }
                        }
                    }
                    if custom {
                        DatePicker("From", selection: timeBinding($customStart), displayedComponents: .hourAndMinute)
                        DatePicker("To", selection: timeBinding($customEnd), displayedComponents: .hourAndMinute)
                        Toggle("I usually leave at", isOn: Binding(
                            get: { customLeave != nil },
                            set: { customLeave = $0 ? TimeOfDay(hour: max(customStart.hour - 1, 0), minute: customStart.minute) : nil }))
                        if let leave = customLeave {
                            DatePicker("Leave", selection: timeBinding(Binding(get: { leave }, set: { customLeave = $0 })),
                                       displayedComponents: .hourAndMinute)
                        }
                    }
                }
                Section("Days") {
                    MultiDatePicker("Days", selection: $picked)
                }
                Section("Place") {
                    Button { choosingPlace = true } label: {
                        Label(place?.name ?? "Where do you work?", systemImage: "mappin.and.ellipse")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle("Add shifts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(picked.count)") { add() }
                        .disabled(picked.isEmpty || chosenTemplate == nil)
                        .accessibilityIdentifier("saveShifts")
                }
            }
            .sheet(isPresented: $choosingPlace) {
                PlaceSearchView(title: "Workplace", offerCurrentLocation: false) { place = $0 }
            }
        }
    }

    private func timeBinding(_ t: Binding<TimeOfDay>) -> Binding<Date> {
        Binding(get: { t.wrappedValue.on(.now) }, set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            t.wrappedValue = TimeOfDay(hour: c.hour ?? 0, minute: c.minute ?? 0)
        })
    }

    private func add() {
        guard let template = chosenTemplate else { return }
        let cal = Calendar.current
        let days = picked.compactMap { cal.date(from: $0) }.sorted()
        planner.add(PlannedEvents.shifts(template: template, days: days, place: place))
        dismiss()
    }
}

/// Own labels and the shift templates.
struct LabelsAndShiftsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlannerStore.self) private var planner
    @State private var newName = ""
    @State private var newColour = Color.pink
    @State private var editingTemplate: ShiftTemplate?

    var body: some View {
        NavigationStack {
            List {
                Section("Labels") {
                    ForEach(EventLabel.presets) { l in
                        Label(l.name, systemImage: l.symbol).foregroundStyle(l.color)
                    }
                    ForEach(planner.customLabels) { l in
                        Label(l.name, systemImage: l.symbol).foregroundStyle(l.color)
                            .swipeActions { Button("Delete", role: .destructive) { planner.deleteLabel(l) } }
                    }
                    HStack {
                        TextField("New label", text: $newName)
                        ColorPicker("", selection: $newColour).labelsHidden()
                        Button("Add") {
                            planner.addLabel(name: newName, colour: Self.hex(newColour))
                            newName = ""
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section("Shifts") {
                    ForEach(planner.templates) { t in
                        Button { editingTemplate = t } label: {
                            Text("\(t.name)  \(t.start.label) to \(t.end.label)")
                                .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        }
                        .swipeActions { Button("Delete", role: .destructive) { planner.deleteTemplate(t) } }
                    }
                    Button("Add a shift") {
                        editingTemplate = ShiftTemplate(name: "", start: TimeOfDay(hour: 9, minute: 0), end: TimeOfDay(hour: 17, minute: 0))
                    }
                }
            }
            .navigationTitle("Labels and shifts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editingTemplate) { t in TemplateEditor(template: t) }
        }
    }

    private static func hex(_ color: Color) -> Int {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        // Colours from the wide picker can lie outside 0...1.
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }
}

private struct TemplateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlannerStore.self) private var planner
    @State var template: ShiftTemplate

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $template.name)
                DatePicker("From", selection: bind($template.start), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: bind($template.end), displayedComponents: .hourAndMinute)
                if template.endsNextDay { Text("Ends the next day").font(.footnote).foregroundStyle(.secondary) }
                Section {
                    Toggle("I usually leave at", isOn: Binding(
                        get: { template.leave != nil },
                        set: { template.leave = $0 ? TimeOfDay(hour: max(template.start.hour - 1, 0), minute: template.start.minute) : nil }))
                    if let leave = template.leave {
                        DatePicker("Leave", selection: bind(Binding(get: { leave }, set: { template.leave = $0 })),
                                   displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("Shifts you add with this template get this leave time, and a commute trip that follows the calendar leaves then.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle("Shift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { planner.saveTemplate(template); dismiss() }
                        .disabled(template.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func bind(_ t: Binding<TimeOfDay>) -> Binding<Date> {
        Binding(get: { t.wrappedValue.on(.now) }, set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            t.wrappedValue = TimeOfDay(hour: c.hour ?? 0, minute: c.minute ?? 0)
        })
    }
}

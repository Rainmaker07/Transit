import SwiftUI
import TransitKit

/// Sets up one scheduled trip: the route, the days and time, the connection, and alerts.
struct CommuteEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bvgClient) private var client
    @Environment(CommuteStore.self) private var store
    @Environment(SavedPlaces.self) private var saved
    @Environment(WalkingStore.self) private var walking
    @Environment(PlannerStore.self) private var planner

    @State private var plan: CommutePlan
    private let isNew: Bool

    @State private var picking: PlaceField?
    @State private var linesText: String
    @State private var extraDay = Date.now
    @State private var dayOff = Date.now
    @State private var preview: CommuteStore.Status?
    @State private var isLoadingPreview = false
    @State private var notificationsDenied = false

    enum PlaceField: String, Identifiable {
        case from, to, via
        var id: String { rawValue }
    }

    init(plan: CommutePlan?, defaultFrom: Place? = nil, defaultTo: Place? = nil) {
        let start = plan ?? CommutePlan(
            name: "Work",
            from: defaultFrom ?? Place(kind: .location, id: "", name: ""),
            to: defaultTo ?? Place(kind: .location, id: "", name: "")
        )
        _plan = State(initialValue: start)
        _linesText = State(initialValue: start.preferences.preferredLines.joined(separator: ", "))
        isNew = plan == nil
    }

    private var isComplete: Bool {
        !plan.from.name.isEmpty && !plan.to.name.isEmpty && (plan.followsCalendar || !plan.weekdays.isEmpty || !plan.extraDays.isEmpty)
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $plan.name)
                    .accessibilityIdentifier("commuteName")
            }

            routeSection
            scheduleSection
            daysSection
            connectionSection
            previewSection
            alertsSection

            if !isNew {
                Section {
                    Button("Delete trip", role: .destructive) {
                        store.delete(plan)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle(isNew ? "New trip" : plan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(!isComplete)
                    .accessibilityIdentifier("saveCommute")
            }
        }
        .sheet(item: $picking) { field in
            PlaceSearchView(
                title: field == .via ? "Via" : field == .from ? "From" : "To",
                stopsOnly: field == .via,
                offerCurrentLocation: false
            ) { place in
                switch field {
                case .from: plan.from = place
                case .to: plan.to = place
                case .via: plan.preferences.via = place
                }
            }
        }
        .alert("Notifications are off", isPresented: $notificationsDenied) {
            Button("OK", role: .cancel) { finish() }
        } message: {
            Text("Allow notifications for Flink in the Settings app to get alerts about this trip.")
        }
        .task(id: previewKey) { await loadPreview() }
    }

    // MARK: Sections

    private var routeSection: some View {
        Section("Route") {
            placeRow("From", place: plan.from, field: .from)
            placeRow("To", place: plan.to, field: .to)
            if saved.home != nil || saved.work != nil {
                HStack {
                    if let home = saved.home, let work = saved.work {
                        Button("Home → Work") { plan.from = home; plan.to = work }
                        Spacer()
                        Button("Work → Home") { plan.from = work; plan.to = home }
                    }
                }
                .buttonStyle(.borderless)
                .font(.footnote)
            }
        }
    }

    private func placeRow(_ label: String, place: Place, field: PlaceField) -> some View {
        Button { picking = field } label: {
            LabeledContent(label) {
                Text(place.name.isEmpty ? "Choose" : place.name)
                    .foregroundStyle(place.name.isEmpty ? Color.accentColor : Color.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("commute-\(field.rawValue)")
    }

    private var scheduleSection: some View {
        Section {
            Toggle("Follow my calendar", isOn: Binding(
                get: { plan.followsCalendar },
                set: { on in
                    plan.calendarLabelID = on ? (plan.calendarLabelID ?? EventLabel.work.id) : nil
                    if on, plan.calendarEdge == nil { plan.calendarEdge = .start }
                }
            ))
            .accessibilityIdentifier("followCalendar")
            if plan.followsCalendar {
                Picker("Label", selection: Binding(get: { plan.calendarLabelID ?? "work" }, set: { plan.calendarLabelID = $0 })) {
                    ForEach(planner.labels) { Text($0.name).tag($0.id) }
                }
                Picker("Trip", selection: Binding(get: { plan.calendarEdge ?? .start }, set: { plan.calendarEdge = $0 })) {
                    Text("To it, before it starts").tag(CommutePlan.CalendarEdge.start)
                    Text("From it, after it ends").tag(CommutePlan.CalendarEdge.end)
                }
                Stepper(value: Binding(get: { plan.bufferMinutes ?? 0 }, set: { plan.bufferMinutes = $0 }), in: 0...120, step: 5) {
                    Text(plan.calendarEdge == .end
                         ? "Leave \(plan.bufferMinutes ?? 0) min after it ends"
                         : "Otherwise arrive \(plan.bufferMinutes ?? 0) min before it starts")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Picker("Time", selection: $plan.timing) {
                    Text("Leave at").tag(CommutePlan.Timing.leaveAt)
                    Text("Arrive by").tag(CommutePlan.Timing.arriveBy)
                }
                .pickerStyle(.segmented)
                DatePicker(
                    plan.timing == .leaveAt ? "I usually leave at" : "I have to be there by",
                    selection: Binding(
                        get: { plan.time.on(.now) },
                        set: { plan.time = TimeOfDay($0) }
                    ),
                    displayedComponents: .hourAndMinute
                )
                WeekdayPicker(weekdays: $plan.weekdays)
            }
        } header: {
            Text("Schedule")
        } footer: {
            Text(plan.followsCalendar
                 ? "The trip follows the shifts and events you put in the calendar, so it only runs on days you have one. Use one trip to work and one home. To work it leaves at the usual leave time you set on the shift, or arrives the margin before the start when there is none."
                 : plan.timing == .leaveAt
                 ? "Flink picks the first connection from this time."
                 : "Flink picks the latest connection that gets you there in time, e.g. for the start of a shift.")
        }
    }

    private var daysSection: some View {
        Section {
            HStack {
                DatePicker("Extra day", selection: $extraDay, in: Date.now..., displayedComponents: .date)
                Button("Add") { plan.extraDays.insert(CommutePlan.dayKey(extraDay)) }
                    .buttonStyle(.borderless)
            }
            HStack {
                DatePicker("Day off", selection: $dayOff, in: Date.now..., displayedComponents: .date)
                Button("Add") { plan.skippedDays.insert(CommutePlan.dayKey(dayOff)) }
                    .buttonStyle(.borderless)
            }
            ForEach(plan.extraDays.sorted(), id: \.self) { day in
                Label(Self.format(day), systemImage: "plus.circle").foregroundStyle(.green)
                    .swipeActions { Button("Remove", role: .destructive) { plan.extraDays.remove(day) } }
            }
            ForEach(plan.skippedDays.sorted(), id: \.self) { day in
                Label(Self.format(day), systemImage: "minus.circle").foregroundStyle(.orange)
                    .swipeActions { Button("Remove", role: .destructive) { plan.skippedDays.remove(day) } }
            }
        } header: {
            Text("Shifts and days off")
        } footer: {
            Text("Add a day outside your usual week, or a holiday when you don't travel. Swipe to remove.")
        }
    }

    private var connectionSection: some View {
        Section {
            Button { picking = .via } label: {
                LabeledContent("Via") {
                    Text(plan.preferences.via?.name ?? "Any").foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            if plan.preferences.via != nil {
                Button("Remove via stop", role: .destructive) { plan.preferences.via = nil }
            }
            TextField("Preferred lines, e.g. U8, M41", text: $linesText)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .onChange(of: linesText) { _, text in
                    plan.preferences.preferredLines = text
                        .split(whereSeparator: { $0 == "," || $0 == " " })
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                }
            Picker("Changes", selection: $plan.preferences.maxTransfers) {
                Text("Any").tag(Int?.none)
                Text("Direct only").tag(Int?.some(0))
                ForEach(1...3, id: \.self) { n in Text("At most \(n)").tag(Int?.some(n)) }
            }
            Stepper(value: $plan.preferences.transferBuffer, in: 0...15) {
                LabeledContent("Extra time to change", value: plan.preferences.transferBuffer == 0 ? "None" : "\(plan.preferences.transferBuffer) min")
            }
            Toggle("Step-free only", isOn: $plan.preferences.stepFree)
            Toggle("With my bike", isOn: $plan.preferences.bike)
            DisclosureGroup("Modes") {
                ForEach([Product.suburban, .subway, .tram, .bus, .regional, .ferry], id: \.self) { product in
                    Toggle(product.displayName, isOn: Binding(
                        get: { !plan.preferences.avoid.contains(product) },
                        set: { use in
                            if use { plan.preferences.avoid.remove(product) } else { plan.preferences.avoid.insert(product) }
                        }
                    ))
                }
            }
        } header: {
            Text("Connection")
        } footer: {
            Text("Walks are timed at your walking speed (\(walking.speed.label)). Connections using your preferred lines are taken first.")
        }
    }

    @ViewBuilder private var previewSection: some View {
        if isComplete {
            Section {
                if isLoadingPreview && preview == nil {
                    ProgressView()
                } else if let journey = preview?.journey, let due = preview?.due {
                    CommuteJourneySummary(journey: journey, due: due, alerts: preview?.alerts ?? [])
                } else if let error = preview?.error {
                    Text(error).foregroundStyle(.secondary)
                }
            } header: {
                Text("Your next connection")
            }
        }
    }

    private var alertsSection: some View {
        Section {
            Toggle("Alerts for this trip", isOn: $plan.alerts)
                .accessibilityIdentifier("commuteAlerts")
            if plan.alerts {
                Stepper(value: $plan.reminderMinutes, in: 0...60, step: 5) {
                    LabeledContent("Remind me", value: plan.reminderMinutes == 0 ? "Off" : "\(plan.reminderMinutes) min before")
                }
            }
        } header: {
            Text("Alerts")
        } footer: {
            Text("A reminder before you leave, and a notification when your connection is late, cancelled, disrupted or has a change that's too tight at your pace. iOS decides when Flink may check in the background, so an alert can come late.")
        }
    }

    // MARK: Actions

    /// Changes that affect which connection is found.
    private var previewKey: String {
        guard let data = try? JSONEncoder().encode([plan.from, plan.to]) else { return "" }
        let prefs = (try? JSONEncoder().encode(plan.preferences)) ?? Data()
        return "\(data.hashValue)|\(prefs.hashValue)|\(plan.effectiveTiming)|\(plan.time.label)|\(plan.calendarLabelID ?? "")|\(plan.calendarEdge?.rawValue ?? "")|\(plan.bufferMinutes ?? 0)|\(plan.weekdays.sorted())"
    }

    private func loadPreview() async {
        guard isComplete else { preview = nil; return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        isLoadingPreview = true
        defer { isLoadingPreview = false }
        preview = await store.preview(plan, client: client, speed: walking.speed)
    }

    private func save() {
        store.save(plan)
        let alerts = plan.alerts
        Task {
            // Ask for notifications now, when it's clear why; if refused, say so before leaving.
            if alerts, !(await CommuteStore.requestPermission()) {
                notificationsDenied = true
                return
            }
            finish()
        }
    }

    private func finish() {
        dismiss()
        let store = store, client = client, speed = walking.speed
        Task { await store.checkAll(client: client, speed: speed) }
    }

    private static func format(_ dayKey: String) -> String {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return dayKey }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// Mon … Sun as round toggles.
struct WeekdayPicker: View {
    @Binding var weekdays: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        // Monday first, as in Germany.
        let order = [2, 3, 4, 5, 6, 7, 1]
        HStack(spacing: 6) {
            ForEach(order, id: \.self) { day in
                let on = weekdays.contains(day)
                Button {
                    if on { weekdays.remove(day) } else { weekdays.insert(day) }
                } label: {
                    Text(calendar.veryShortWeekdaySymbols[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
    }
}

/// The connection a plan takes: leave time, lines, arrival, and anything wrong with it.
struct CommuteJourneySummary: View {
    let journey: Journey
    let due: Date
    let alerts: [CommuteAlert]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Leave \(Format.time(journey.departure))").font(.headline).monospacedDigit()
                Spacer()
                Text("arrive \(Format.time(journey.arrival))").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            HStack(spacing: 4) {
                ForEach(Array(journey.transitLegs.enumerated()), id: \.offset) { _, leg in
                    LineBadge(line: leg.line, compact: true)
                }
                Text(due.formatted(.dateTime.weekday(.wide))).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(alerts, id: \.self) { alert in
                Label(alert.title, systemImage: alert.kind == .cancelled ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(alert.kind == .cancelled ? .red : .orange)
            }
        }
    }
}

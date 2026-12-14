import Foundation
import Observation
import SwiftUI
import TransitKit

/// The user's calendar: planned events, their labels and the shift templates.
@MainActor
@Observable
final class PlannerStore {
    private(set) var events: [PlannedEvent] = []
    private(set) var customLabels: [EventLabel] = []
    private(set) var templates: [ShiftTemplate] = ShiftTemplate.defaults

    private static let eventsKey = "plannedEvents"
    private static let labelsKey = "plannedLabels"
    private static let templatesKey = "shiftTemplates"

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Self.eventsKey), let v = try? JSONDecoder().decode([PlannedEvent].self, from: data) { events = v }
        if let data = d.data(forKey: Self.labelsKey), let v = try? JSONDecoder().decode([EventLabel].self, from: data) { customLabels = v }
        if let data = d.data(forKey: Self.templatesKey), let v = try? JSONDecoder().decode([ShiftTemplate].self, from: data) { templates = v }
    }

    var labels: [EventLabel] { EventLabel.presets + customLabels }

    func label(_ id: String) -> EventLabel { labels.first { $0.id == id } ?? .other }

    func events(on day: Date) -> [PlannedEvent] { PlannedEvents.events(events, on: day) }

    var upcoming: [PlannedEvent] { PlannedEvents.upcoming(events, after: .now) }

    func save(_ event: PlannedEvent) {
        if let i = events.firstIndex(where: { $0.id == event.id }) { events[i] = event } else { events.append(event) }
        persist()
    }

    func add(_ new: [PlannedEvent]) {
        events.append(contentsOf: new)
        persist()
    }

    func delete(_ event: PlannedEvent) {
        events.removeAll { $0.id == event.id }
        persist()
    }

    func addLabel(name: String, colour: Int) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        customLabels.append(EventLabel(id: UUID().uuidString, name: trimmed, colour: colour, symbol: "tag.fill"))
        persist()
    }

    func deleteLabel(_ label: EventLabel) {
        customLabels.removeAll { $0.id == label.id }
        for i in events.indices where events[i].labelID == label.id { events[i].labelID = EventLabel.other.id }
        persist()
    }

    func saveTemplate(_ t: ShiftTemplate) {
        if let i = templates.firstIndex(where: { $0.id == t.id }) { templates[i] = t } else { templates.append(t) }
        persist()
    }

    func deleteTemplate(_ t: ShiftTemplate) {
        templates.removeAll { $0.id == t.id }
        persist()
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(events) { d.set(data, forKey: Self.eventsKey) }
        if let data = try? JSONEncoder().encode(customLabels) { d.set(data, forKey: Self.labelsKey) }
        if let data = try? JSONEncoder().encode(templates) { d.set(data, forKey: Self.templatesKey) }
        CommuteStore.shared.calendarChanged()
    }
}

extension EventLabel {
    var color: Color {
        Color(red: Double((colour >> 16) & 0xFF) / 255, green: Double((colour >> 8) & 0xFF) / 255, blue: Double(colour & 0xFF) / 255)
    }
}

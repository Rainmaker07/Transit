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
        persistTemplates()
        persist()
    }

    func deleteTemplate(_ t: ShiftTemplate) {
        templates.removeAll { $0.id == t.id }
        persistTemplates()
        persist()
    }

    private func persist() {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(events) { d.set(data, forKey: Self.eventsKey) }
        if let data = try? JSONEncoder().encode(customLabels) { d.set(data, forKey: Self.labelsKey) }
        CommuteStore.shared.calendarChanged()
        CloudSync.shared.localChanged()
    }

    /// The templates are only saved once the user has changed them; until then every device has the same defaults.
    private func persistTemplates() {
        if let data = try? JSONEncoder().encode(templates) { UserDefaults.standard.set(data, forKey: Self.templatesKey) }
    }

    // MARK: iCloud

    private var templatesChanged: Bool { UserDefaults.standard.data(forKey: Self.templatesKey) != nil }

    /// Events, the user's own labels and, once changed, the shift templates, as items for iCloud sync.
    func syncItems() -> [SyncItem] {
        var items: [SyncItem] = []
        for event in events {
            if let data = SyncCoding.encode(event) { items.append(SyncItem(kind: SyncCoding.eventKind, id: event.id.uuidString, payload: data)) }
        }
        for label in customLabels {
            if let data = SyncCoding.encode(label) { items.append(SyncItem(kind: SyncCoding.labelKind, id: label.id, payload: data)) }
        }
        if templatesChanged {
            for template in templates {
                if let data = SyncCoding.encode(template) { items.append(SyncItem(kind: SyncCoding.templateKind, id: template.id.uuidString, payload: data)) }
            }
        }
        return items
    }

    func canApply(_ item: SyncItem) -> Bool {
        switch item.kind {
        case SyncCoding.eventKind: return SyncCoding.decode(PlannedEvent.self, from: item.payload) != nil
        case SyncCoding.labelKind: return SyncCoding.decode(EventLabel.self, from: item.payload) != nil
        case SyncCoding.templateKind: return SyncCoding.decode(ShiftTemplate.self, from: item.payload) != nil
        default: return false
        }
    }

    /// Takes the events, labels and shift templates iCloud added, changed or removed.
    func applySync(_ outcome: SyncOutcome) {
        let removals = outcome.remove.compactMap(SyncItem.split)
        var changed = false
        var templatesTouched = false
        for (kind, id) in removals {
            switch kind {
            case SyncCoding.eventKind:
                events.removeAll { $0.id.uuidString == id }; changed = true
            case SyncCoding.labelKind:
                customLabels.removeAll { $0.id == id }; changed = true
            case SyncCoding.templateKind:
                templates.removeAll { $0.id.uuidString == id }; templatesTouched = true; changed = true
            default: break
            }
        }
        // Another device's templates replace the defaults this one still has.
        if !templatesChanged, outcome.apply.contains(where: { $0.kind == SyncCoding.templateKind }) { templates = [] }
        for item in outcome.apply {
            switch item.kind {
            case SyncCoding.eventKind:
                guard let event = SyncCoding.decode(PlannedEvent.self, from: item.payload) else { continue }
                if let i = events.firstIndex(where: { $0.id == event.id }) { events[i] = event } else { events.append(event) }
                changed = true
            case SyncCoding.labelKind:
                guard let label = SyncCoding.decode(EventLabel.self, from: item.payload) else { continue }
                if let i = customLabels.firstIndex(where: { $0.id == label.id }) { customLabels[i] = label } else { customLabels.append(label) }
                changed = true
            case SyncCoding.templateKind:
                guard let template = SyncCoding.decode(ShiftTemplate.self, from: item.payload) else { continue }
                if let i = templates.firstIndex(where: { $0.id == template.id }) { templates[i] = template } else { templates.append(template) }
                templatesTouched = true
                changed = true
            default: break
            }
        }
        guard changed else { return }
        if templatesTouched { persistTemplates() }
        persist()
    }
}

extension EventLabel {
    var color: Color {
        Color(red: Double((colour >> 16) & 0xFF) / 255, green: Double((colour >> 8) & 0xFF) / 255, blue: Double(colour & 0xFF) / 255)
    }
}

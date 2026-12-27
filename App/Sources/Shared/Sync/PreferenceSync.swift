import Foundation
import TransitKit

/// Keeps settings, saved places and commute trips in step through iCloud's key-value store.
/// Each key is its own setting: when two devices changed the same one, the newer change wins.
@MainActor
final class PreferenceSync {
    static let shared = PreferenceSync()

    /// Settings that mean the same on every device. Notification state, the push server, install dates
    /// and the like are left out on purpose.
    static let keys: [String] = [
        // Settings
        "vbbOnly", "routePreferences", "walkingSpeed", "maxWalkToStop", "scheduledTimes", "navigationApp",
        "hasDeutschlandticket", "calendarWeekView", "describeRoadSide",
        "weatherHints", "weatherPrecision", "winterHints", "winterStrength",
        "liveActivity", "liveTripAlerts", "leaveNowActivity", "lineDisruptionAlerts",
        // Saved places
        "savedHome", "savedWork", "favouriteStops",
        // Commute trips
        "commutePlans",
    ]

    private struct Meta: Codable {
        /// The value both sides had when they were last in step.
        var seen: String?
        /// The value of this device when last looked at, and since when it has had it.
        var local: String?
        var localModified: Date
    }

    private static let metaKey = "sync.prefs"
    private let cloud = NSUbiquitousKeyValueStore.default
    private let defaults = UserDefaults.standard
    private var started = false
    private var scheduled: Task<Void, Never>?

    func start() {
        guard !started else { sync(); return }
        started = true
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: cloud, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                               object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSync() }
        }
        cloud.synchronize()
        sync()
    }

    /// Forgets what was in step, so the next sync joins this device with iCloud again.
    func reset() {
        defaults.removeObject(forKey: Self.metaKey)
    }

    private func scheduleSync() {
        guard CloudSync.shared.isEnabled else { return }
        scheduled?.cancel()
        scheduled = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            sync()
        }
    }

    func sync() {
        guard CloudSync.shared.isEnabled else { return }
        var metas = loadMeta()
        var metasChanged = false
        var pulled = false
        let now = Date()
        for key in Self.keys {
            let localValue = defaults.object(forKey: key)
            let cloudValue = cloud.object(forKey: key)
            let local = Self.fingerprint(localValue)
            let remote = Self.fingerprint(cloudValue)
            var meta = metas[key] ?? Meta(seen: nil, local: local, localModified: .distantPast)
            // When this device's value last changed.
            if meta.local != local || metas[key] == nil {
                meta.local = local
                meta.localModified = now
            }
            let cloudModified = (cloud.object(forKey: key + ".m") as? Double).map { Date(timeIntervalSince1970: $0) }
            switch PreferenceMerge.decide(local: local, cloud: remote, lastSeen: meta.seen,
                                          localModified: meta.localModified, cloudModified: cloudModified) {
            case .none:
                meta.seen = local
            case .push:
                if let localValue { cloud.set(localValue, forKey: key) } else { cloud.removeObject(forKey: key) }
                cloud.set(now.timeIntervalSince1970, forKey: key + ".m")
                meta.seen = local
            case .pull:
                if let cloudValue { defaults.set(cloudValue, forKey: key) } else { defaults.removeObject(forKey: key) }
                meta.seen = remote
                meta.local = remote
                pulled = true
            }
            if metas[key].map({ $0.seen != meta.seen || $0.local != meta.local || $0.localModified != meta.localModified }) ?? true {
                metas[key] = meta
                metasChanged = true
            }
        }
        if metasChanged { saveMeta(metas) }
        if pulled { NotificationCenter.default.post(name: .preferencesSynced, object: nil) }
    }

    /// A fingerprint of a setting's value, nil when it isn't set.
    private static func fingerprint(_ value: Any?) -> String? {
        guard let value,
              let data = try? PropertyListSerialization.data(fromPropertyList: ["v": value], format: .binary, options: 0) else { return nil }
        return SyncEngine.fingerprint(data)
    }

    private func loadMeta() -> [String: Meta] {
        defaults.data(forKey: Self.metaKey).flatMap { try? JSONDecoder().decode([String: Meta].self, from: $0) } ?? [:]
    }

    private func saveMeta(_ metas: [String: Meta]) {
        if let data = try? JSONEncoder().encode(metas) { defaults.set(data, forKey: Self.metaKey) }
    }
}

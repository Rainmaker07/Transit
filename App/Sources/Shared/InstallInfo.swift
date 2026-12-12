import Foundation
import UserNotifications

/// The app's version, and when an install made with Xcode stops working.
///
/// An app installed from Xcode carries a provisioning profile (embedded.mobileprovision). Once it
/// expires, iOS won't launch the app until it is installed again from Xcode: after 7 days with a
/// free Apple ID, after a year with a paid developer account. Apps from the App Store or TestFlight,
/// and simulator builds, carry no such profile.
struct InstallInfo {
    struct Profile {
        var name: String
        var teamName: String?
        var created: Date
        var expires: Date

        /// Free Apple IDs get profiles that last 7 days.
        var isFreeAccount: Bool { expires.timeIntervalSince(created) <= 8 * 24 * 3600 }

        func daysLeft(from now: Date = .now) -> Int {
            let start = Calendar.current.startOfDay(for: now)
            let end = Calendar.current.startOfDay(for: expires)
            return Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0
        }
    }

    var version: String
    var build: String
    var installed: Date?
    var profile: Profile?

    static let current = InstallInfo(bundle: .main)

    init(bundle: Bundle) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        profile = bundle.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap(Self.parseProfile)
        installed = Self.installDate(bundle: bundle, version: version, build: build, profile: profile)
    }

    /// iOS sets the file dates inside an installed app to 1 January 1970, so the bundle can't say when it
    /// was installed. Instead, remember the first launch of each install: a new install has a different
    /// version, executable or signing profile.
    static func installDate(bundle: Bundle, version: String, build: String, profile: Profile?,
                            defaults: UserDefaults = .standard, now: Date = .now) -> Date? {
        let executableSize = bundle.executableURL
            .flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? NSNumber }
            .map { $0.intValue } ?? 0
        let fingerprint = [version, build, String(executableSize),
                           String(Int(profile?.created.timeIntervalSince1970 ?? 0))].joined(separator: "|")
        if defaults.string(forKey: "installFingerprint") == fingerprint,
           let date = defaults.object(forKey: "installDate") as? Date {
            return date
        }
        // A real file date (simulator builds have one) is better than the first launch.
        let fileDate = (try? FileManager.default.attributesOfItem(atPath: bundle.bundlePath))?[.creationDate] as? Date
        let date = fileDate.flatMap { $0 > Date(timeIntervalSince1970: 1_000_000_000) && $0 <= now ? $0 : nil } ?? now
        defaults.set(fingerprint, forKey: "installFingerprint")
        defaults.set(date, forKey: "installDate")
        return date
    }

    /// The profile is a signed (CMS) container around a plain XML property list.
    static func parseProfile(_ data: Data) -> Profile? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
              let expires = plist["ExpirationDate"] as? Date
        else { return nil }
        return Profile(
            name: plist["Name"] as? String ?? "",
            teamName: plist["TeamName"] as? String,
            created: plist["CreationDate"] as? Date ?? expires,
            expires: expires
        )
    }
}

/// A local notification the day before the install expires.
enum ReinstallReminder {
    static let enabledKey = "reinstallReminder"
    private static let identifier = "reinstall-reminder"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Asks for permission and schedules the reminder. Returns false if notifications are not allowed.
    static func enable() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        UserDefaults.standard.set(granted, forKey: enabledKey)
        if granted { await schedule() }
        return granted
    }

    static func disable() {
        UserDefaults.standard.set(false, forKey: enabledKey)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// Re-schedules for the current install; call at launch, since a reinstall moves the date.
    static func schedule() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard isEnabled, let expires = InstallInfo.current.profile?.expires else { return }

        // The evening before, or a couple of hours ahead when that has passed.
        var fire = Calendar.current.date(byAdding: .day, value: -1, to: expires) ?? expires
        fire = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: fire) ?? fire
        if fire <= .now { fire = expires.addingTimeInterval(-2 * 3600) }
        guard fire > .now else { return }

        let content = UNMutableNotificationContent()
        content.title = "Reinstall Flink"
        content.body = "This install stops working \(expires.formatted(date: .abbreviated, time: .shortened)). Connect your iPhone and press Run in Xcode to renew it."
        content.sound = .default
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}

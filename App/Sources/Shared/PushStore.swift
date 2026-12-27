import Foundation
import Observation
import Security
import TransitKit
import UIKit
import UserNotifications

/// Optional push notifications through the user's own Flink push server (see server/README.md).
/// Off by default. They need the Push Notifications capability, which needs a paid Apple developer
/// account; with a free account registering fails and Flink keeps its local alerts.
@MainActor
@Observable
final class PushStore {
    static let shared = PushStore()

    enum Status: Equatable {
        case off
        case registering
        case needsServer
        case active
        case failed(String)

        var text: String {
            switch self {
            case .off: return "Off"
            case .registering: return "Registering…"
            case .needsServer: return "Waiting for a server address"
            case .active: return "On"
            case let .failed(message): return message
            }
        }
    }

    private(set) var status: Status = .off
    private(set) var deviceToken: String?
    private(set) var lastSent: Date?
    /// The token with which the server may start a Live Activity (iOS 17.2 and later).
    private(set) var startToken: String?

    var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "pushEnabled")
            if enabled { register() } else { disable() }
        }
    }

    var serverAddress: String {
        didSet { UserDefaults.standard.set(serverAddress, forKey: "pushServer") }
    }

    /// Whether the server follows the user's trips, so the app can leave delay alerts to it.
    var isActive: Bool { status == .active }

    // MARK: Who tells

    /// Journeys the server confirmed it follows, by watch id. Kept over restarts: the server goes on
    /// following them while the app starts again.
    @ObservationIgnored private var confirmed = Set(UserDefaults.standard.stringArray(forKey: "pushConfirmed") ?? []) {
        didSet { UserDefaults.standard.set(Array(confirmed), forKey: "pushConfirmed") }
    }
    /// What the server can tell besides delays and cancellations; older ones don't say.
    @ObservationIgnored private var abilities = Set(UserDefaults.standard.stringArray(forKey: "pushAbilities") ?? []) {
        didSet { UserDefaults.standard.set(Array(abilities), forKey: "pushAbilities") }
    }

    /// Whether the server tells the user about this journey, so that the app must not. False when the
    /// server never took the journey or can't be reached: then the app's own alerts are all there is.
    func follows(journeyId: String, kind: PushProtocol.Watch.Kind) -> Bool {
        guard enabled, status == .active || status == .registering else { return false }
        return confirmed.contains(PushProtocol.Watch.id(journeyId: journeyId, kind: kind))
    }

    /// Whether the server notices changes that no longer work.
    var tellsMissedChanges: Bool { abilities.contains("missed") }
    /// Whether the server can show a trip on a page for others.
    var canShareTrips: Bool { isActive && abilities.contains("share") }

    private init() {
        enabled = UserDefaults.standard.bool(forKey: "pushEnabled")
        serverAddress = UserDefaults.standard.string(forKey: "pushServer") ?? BuiltInKeys.current.pushServer ?? ""
        if enabled { status = .registering }
    }

    // MARK: Registration

    /// Asks iOS for a device token; the answer comes to the app delegate.
    func register() {
        guard enabled else { return }
        status = .registering
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func didRegister(token: Data) {
        deviceToken = PushProtocol.hex(token)
        Task { await sendDevice() }
    }

    func didFail(_ error: Error) {
        deviceToken = nil
        let nsError = error as NSError
        let explained = PushProtocol.explain(registrationError: "\(nsError.localizedDescription) \(nsError.userInfo)")
        status = .failed(explained.hasPrefix("Couldn't register")
                         ? "Couldn't register for push notifications: \(nsError.localizedDescription)" : explained)
    }

    private func disable() {
        let token = deviceToken
        status = .off
        UIApplication.shared.unregisterForRemoteNotifications()
        confirmed = []
        if let token { Task { _ = try? await request("DELETE", "v1/devices/\(token)", body: Optional<Int>.none) } }
        deviceToken = nil
    }

    /// Sends the device to the server; call again after changing the address.
    func sendDevice() async {
        guard enabled, let token = deviceToken else { return }
        guard PushProtocol.baseURL(serverAddress) != nil else {
            status = .needsServer
            return
        }
        let device = PushProtocol.Device(
            token: token,
            environment: Self.apsEnvironment,
            bundleId: Bundle.main.bundleIdentifier ?? "",
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            startToken: startToken
        )
        do {
            struct Answer: Decodable { var tells: [String]? }
            let answer = try await request("POST", "v1/devices", body: device)
            abilities = Set((try? JSONDecoder().decode(Answer.self, from: answer))?.tells ?? [])
            status = .active
            lastSent = .now
            // Live Activities that got their token before the server could be reached.
            await LiveActivityPush.resync()
        } catch {
            status = .failed("The push server didn't answer: \(error.localizedDescription)")
        }
    }

    /// Tries again when the server couldn't be reached before, e.g. when Flink was opened without a connection.
    func retryIfNeeded() async {
        guard enabled, case .failed = status, deviceToken != nil else { return }
        await sendDevice()
    }

    /// Asks the server for a test notification.
    func sendTest() async -> String {
        guard let token = deviceToken else { return "No device token yet." }
        do {
            try await request("POST", "v1/test", body: ["token": token])
            return "Sent. The notification should arrive in a few seconds."
        } catch {
            return "The server couldn't send it: \(error.localizedDescription)"
        }
    }

    // MARK: Journeys

    /// Has the server follow a journey until it arrives.
    /// - Returns: whether it does; if not, the app has to tell about delays itself.
    @discardableResult
    func watch(_ journey: Journey, kind: PushProtocol.Watch.Kind, title: String) async -> Bool {
        guard isActive, let token = deviceToken,
              var watch = PushProtocol.Watch(journey: journey, token: token, kind: kind, title: title) else { return false }
        // The choices are about the trip the user is on; a commute is told as before.
        if kind == .trip {
            let muted = AlertPreferences.saved().muted
            watch.never = muted.never
            watch.quiet = muted.withActivity
        }
        // A trip with stops is several journeys, which only a server that says so can look up.
        if StopTrips.isToken(watch.refreshToken), !abilities.contains("stops") { return false }
        do {
            try await request("PUT", "v1/watches/\(watch.id)", body: watch)
        } catch {
            // It may have forgotten this phone: introduce it again, once.
            await sendDevice()
            guard isActive, (try? await request("PUT", "v1/watches/\(watch.id)", body: watch)) != nil else {
                confirmed.remove(watch.id)
                return false
            }
        }
        confirmed.insert(watch.id)
        return true
    }

    func unwatch(journeyId: String, kind: PushProtocol.Watch.Kind) async {
        guard isActive, let token = deviceToken else { return }
        let id = PushProtocol.Watch.id(journeyId: journeyId, kind: kind)
        confirmed.remove(id)
        try? await request("DELETE", "v1/watches/\(id)?token=\(token)", body: Optional<Int>.none)
    }

    // MARK: Sharing

    /// Puts the followed journey on a page anyone with the link can open.
    /// - Parameter previous: the id of the link shared before, which then stays the same.
    /// - Returns: the id and the address of the page.
    func share(watchId: String, previous: String?) async throws -> (id: String, url: URL) {
        struct Body: Encodable { var token: String; var id: String? }
        struct Answer: Decodable { var id: String }
        guard let token = deviceToken, let base = PushProtocol.baseURL(serverAddress) else { throw URLError(.badURL) }
        let data = try await request("PUT", "v1/shares/\(watchId)", body: Body(token: token, id: previous))
        let id = try JSONDecoder().decode(Answer.self, from: data).id
        return (id, base.appendingPathComponent("t").appendingPathComponent(id))
    }

    /// The address of a shared page.
    func shareURL(id: String) -> URL? {
        PushProtocol.baseURL(serverAddress)?.appendingPathComponent("t").appendingPathComponent(id)
    }

    func stopSharing(watchId: String) async {
        guard let token = deviceToken else { return }
        try? await request("DELETE", "v1/shares/\(watchId)?token=\(token)", body: Optional<Int>.none)
    }

    // MARK: Live Activities

    func didReceive(startToken data: Data) {
        let token = PushProtocol.hex(data)
        guard token != startToken else { return }
        startToken = token
        Task { await sendDevice() }
    }

    private struct ActivityRegistration<State: Encodable>: Encodable {
        var token: String
        var activityToken: String
        var destination: String
        var state: State
    }

    /// Tells the server which Live Activity follows a journey and what it shows now, so it can
    /// update it by push.
    func register<State: Encodable>(activityToken data: Data, watchId: String, destination: String, state: State) async {
        guard isActive, let token = deviceToken else { return }
        let body = ActivityRegistration(token: token, activityToken: PushProtocol.hex(data), destination: destination, state: state)
        try? await request("PUT", "v1/activities/\(watchId)", body: body)
    }

    // MARK: Server

    /// An optional shared secret the server asks for, kept in the Keychain.
    var secret: String {
        get { Self.readSecret() ?? BuiltInKeys.current.secret(forServer: serverAddress) ?? "" }
        // The built-in one isn't kept, so that a later build can bring a new one.
        set { Self.writeSecret(newValue == BuiltInKeys.current.secret(forServer: serverAddress) ? "" : newValue) }
    }
    /// What the user typed, which is all the settings screen shows.
    var ownSecret: String { Self.readSecret() ?? "" }
    var usesBuiltInSecret: Bool { ownSecret.isEmpty && BuiltInKeys.current.secret(forServer: serverAddress) != nil }

    @discardableResult
    private func request<Body: Encodable>(_ method: String, _ path: String, body: Body?) async throws -> Data {
        guard let base = PushProtocol.baseURL(serverAddress),
              let url = URL(string: path, relativeTo: base.appendingPathComponent("")) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Read once: every look is a trip to the Keychain.
        let secret = secret
        if !secret.isEmpty { request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try PushProtocol.encoder().encode(body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // The server says why in {"error": "..."}; show that too.
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            let text = reason.map { "HTTP \(http.statusCode): \($0)" } ?? "HTTP \(http.statusCode)"
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: text])
        }
        return data
    }

    /// Builds from Xcode get development tokens; TestFlight and App Store builds production ones.
    private static var apsEnvironment: String {
        #if DEBUG
        return "development"
        #else
        return Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") == nil ? "production" : "development"
        #endif
    }

    private static let keychainService = "de.rainmaker07.transit.push"

    private static func readSecret() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: "secret",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeSecret(_ value: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: keychainService,
                                    kSecAttrAccount as String: "secret"]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Receives the device token for push notifications, and shows notifications while Flink is open.
final class AppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in PushStore.shared.register() }
        // Here rather than with the first view: the watch can wake the app in the background.
        Task { @MainActor in WatchLink.shared.start() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in PushStore.shared.didRegister(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushStore.shared.didFail(error) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in await LiveTripStore.shared.openFromNotification() }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

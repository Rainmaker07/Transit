import Foundation
import Observation
import Security
import TransitKit

/// The Deutsche Bahn keys the user entered (kept in the Keychain, never in the code), and the live
/// state of lifts and escalators near the platforms of open connections.
@MainActor
@Observable
final class LiftStatusStore {
    private(set) var credentials: DBCredentials?
    /// The free accessibility.cloud app token, for lifts and escalators of all stations (U-Bahn too).
    private(set) var cloudToken: String?
    /// Facilities by platform id, with when they were loaded.
    private var cache: [String: (facilities: [Facility], loaded: Date)] = [:]
    private var loading: Set<String> = []
    private(set) var lastError: String?
    /// All lifts and escalators in Berlin from accessibility.cloud, for the overview screen.
    private(set) var network: [Facility] = []
    private(set) var networkLoaded: Date?
    private(set) var networkLoading = false
    private(set) var networkError: String?

    private static let service = "de.rainmaker07.transit.db-api"

    init() {
        let keys = DBCredentials(clientId: Self.read("clientId") ?? "", apiKey: Self.read("apiKey") ?? "")
        credentials = keys.isComplete ? keys : Self.builtInCredentials
        let token = Self.read("cloudToken") ?? ""
        cloudToken = token.isEmpty ? BuiltInKeys.current.cloudToken : token
    }

    private static var builtInCredentials: DBCredentials? {
        let keys = DBCredentials(clientId: BuiltInKeys.current.dbClientId ?? "", apiKey: BuiltInKeys.current.dbApiKey ?? "")
        return keys.isComplete ? keys : nil
    }

    /// Whether the keys in use came with this build, so there is nothing of the user's to remove.
    var usesBuiltInDB: Bool { credentials != nil && credentials == Self.builtInCredentials }
    var usesBuiltInCloud: Bool { cloudToken != nil && cloudToken == BuiltInKeys.current.cloudToken }

    var isConfigured: Bool { credentials != nil || cloudToken != nil }
    var hasDBKeys: Bool { credentials != nil }
    var hasCloudToken: Bool { cloudToken != nil }

    func saveCloud(token: String) {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        Self.write("cloudToken", clean)
        cloudToken = clean.isEmpty ? BuiltInKeys.current.cloudToken : clean
        cache = [:]
    }

    func removeCloud() {
        Self.delete("cloudToken")
        cloudToken = BuiltInKeys.current.cloudToken
        cache = [:]
    }

    /// Tries the token with one request at Alexanderplatz. Nil when it works.
    static func testCloud(_ token: String) async -> String? {
        do {
            let found = try await AccessibilityCloudClient(token: token)
                .facilities(near: Coordinate(latitude: 52.5219, longitude: 13.4132), radius: 500)
            return found.isEmpty ? "The token works, but accessibility.cloud listed no lifts or escalators at Alexanderplatz." : nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Keys

    func save(_ keys: DBCredentials) {
        Self.write("clientId", keys.clientId)
        Self.write("apiKey", keys.apiKey)
        credentials = keys.isComplete ? keys : nil
        cache = [:]
        lastError = nil
    }

    func remove() {
        Self.delete("clientId")
        Self.delete("apiKey")
        credentials = Self.builtInCredentials
        cache = [:]
        lastError = nil
    }

    /// Tries the keys with one request at Berlin Hauptbahnhof. Nil when they work.
    static func test(_ keys: DBCredentials) async -> String? {
        do {
            let found = try await FaStaClient(credentials: keys)
                .facilities(near: Coordinate(latitude: 52.5251, longitude: 13.3694), radius: 300)
            return found.isEmpty ? "The keys work, but Deutsche Bahn listed no lifts at Hauptbahnhof." : nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Whole network

    func loadNetwork(force: Bool = false) async {
        guard let cloudToken, !networkLoading else { return }
        if !force, let loaded = networkLoaded, Date.now.timeIntervalSince(loaded) < 5 * 60 { return }
        networkLoading = true
        defer { networkLoading = false }
        do {
            network = try await AccessibilityCloudClient(token: cloudToken).berlin()
            networkLoaded = .now
            networkError = nil
        } catch {
            networkError = error.localizedDescription
        }
    }

    // MARK: Status

    func facilities(for platform: PlatformExitInfo) -> [Facility]? {
        cache[platform.id]?.facilities
    }

    /// Loads the lifts and escalators around a platform when the cached state is older than five minutes.
    func load(_ platform: PlatformExitInfo) async {
        guard credentials != nil || cloudToken != nil,
              let center = platform.center ?? platform.exits.compactMap(\.coordinate).first,
              !loading.contains(platform.id) else { return }
        if let cached = cache[platform.id], Date.now.timeIntervalSince(cached.loaded) < 5 * 60 { return }
        loading.insert(platform.id)
        defer { loading.remove(platform.id) }
        var found: [Facility] = []
        var failure: String?
        // Deutsche Bahn only knows its own stations: lifts and escalators of the S-Bahn and regional trains.
        let isDB = platform.lines.contains(where: { $0.hasPrefix("S") || $0.hasPrefix("R") || $0.hasPrefix("F") })
            || platform.exits.contains(where: { $0.source?.contains("Deutsche Bahn") ?? false })
        if let credentials, isDB {
            do { found = try await FaStaClient(credentials: credentials).facilities(near: center, radius: 250) }
            catch { failure = error.localizedDescription }
        }
        if let cloudToken {
            do {
                let extra = try await AccessibilityCloudClient(token: cloudToken).facilities(near: center, radius: 250)
                found = AccessibilityCloudClient.merge(found, extra)
            } catch { failure = failure ?? error.localizedDescription }
        }
        if failure == nil || !found.isEmpty { cache[platform.id] = (found, .now) }
        lastError = failure
    }

    // MARK: Keychain

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ account: String, _ value: String) {
        delete(account)
        guard !value.isEmpty else { return }
        var item = query(account)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}

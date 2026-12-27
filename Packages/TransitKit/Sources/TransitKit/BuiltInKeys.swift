import Foundation

/// Keys a build may come with, so that whoever installs it has nothing to type. The TestFlight
/// workflow writes them into BuiltInKeys.json from the repository's secrets; other builds have none.
/// What the user enters in Flink goes first.
public struct BuiltInKeys: Decodable, Hashable, Sendable {
    public var dbClientId: String?
    public var dbApiKey: String?
    public var cloudToken: String?
    public var pushServer: String?
    public var pushSecret: String?

    public init() {}

    public static func decode(_ data: Data) -> BuiltInKeys {
        var keys = (try? JSONDecoder().decode(BuiltInKeys.self, from: data)) ?? BuiltInKeys()
        for path in [\BuiltInKeys.dbClientId, \.dbApiKey, \.cloudToken, \.pushServer, \.pushSecret] {
            let value = keys[keyPath: path]?.trimmingCharacters(in: .whitespacesAndNewlines)
            keys[keyPath: path] = value?.isEmpty == false ? value : nil
        }
        return keys
    }

    public static let current: BuiltInKeys = Bundle.main.url(forResource: "BuiltInKeys", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.map(decode) ?? BuiltInKeys()

    /// The built-in secret, only for the server it belongs to.
    public func secret(forServer address: String) -> String? {
        guard let pushServer, let theirs = PushProtocol.baseURL(address), theirs == PushProtocol.baseURL(pushServer)
        else { return nil }
        return pushSecret
    }
}

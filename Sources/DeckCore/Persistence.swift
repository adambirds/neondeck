import Foundation
import Security

/// Saves deck settings, overlay text and hotkeys between launches.
@MainActor
public final class DeckPersistence {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = DeckPersistence.sharedDefaults) {
        self.defaults = defaults
    }

    /// The stable app's defaults. Dev builds ("NeonDeck Dev", a different
    /// bundle ID) read and write the same settings through this suite.
    public static var sharedDefaults: UserDefaults {
        let stableID = "app.neondeck.mac"
        guard let id = Bundle.main.bundleIdentifier, id != stableID, id.hasPrefix(stableID) else { return .standard }
        return UserDefaults(suiteName: stableID) ?? .standard
    }

    public func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    public func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    public enum Key {
        public static let settings = "neondeck.settings"
        public static let overlay = "neondeck.overlay"
        public static let hotkeys = "neondeck.hotkeys"
        public static let connection = "neondeck.connection"
        public static let twitch = "neondeck.twitch"
    }
}

/// How to reach OBS when not using the Mac's own OBS config.
public struct ConnectionSettings: Codable, Sendable, Equatable {
    /// On the Mac: read host, port and password from OBS's own WebSocket config.
    public var useLocalOBSConfig = true
    public var host = "127.0.0.1"
    public var port = 4455

    public init() {}
}

/// The OBS WebSocket password, kept in the Keychain rather than UserDefaults.
public enum PasswordStore {
    private static let item = KeychainItem(service: "NeonDeck.OBSWebSocket", account: "obs")

    public static func read() -> String? { item.read().flatMap { String(data: $0, encoding: .utf8) } }

    @discardableResult
    public static func write(_ password: String) -> Bool { item.write(password.isEmpty ? nil : Data(password.utf8)) }
}

/// One generic password in the Keychain.
public struct KeychainItem: Sendable {
    public let service: String
    public let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    private var base: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func read() -> Data? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    /// Replaces the stored value; nil deletes it.
    @discardableResult
    public func write(_ data: Data?) -> Bool {
        guard let data else {
            SecItemDelete(base as CFDictionary)
            return true
        }
        // Update in place: deleting and re-adding gives the item a new
        // access list, so macOS would ask other builds for access again.
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        var add = base
        add[kSecValueData as String] = data
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

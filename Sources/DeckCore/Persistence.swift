import Foundation
import Security

/// Saves deck settings, overlay text and hotkeys between launches.
@MainActor
public final class DeckPersistence {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
    private static let service = "NeonDeck.OBSWebSocket"
    private static let account = "obs"

    public static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func write(_ password: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !password.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

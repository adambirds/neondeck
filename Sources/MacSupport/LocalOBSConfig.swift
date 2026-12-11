#if os(macOS)
import DeckCore
import Foundation
import OBSKit

/// Reads the WebSocket settings OBS saves on this Mac, so the deck connects
/// with no setup.
public enum LocalOBSConfig {
    public static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/obs-studio/plugin_config/obs-websocket/config.json")
    }

    public static func endpoint() -> OBSEndpoint? {
        guard let data = try? Data(contentsOf: url), let config = try? JSON.parse(data) else { return nil }
        let authRequired = config["auth_required"]?.bool ?? true
        return OBSEndpoint(
            host: "127.0.0.1",
            port: config["server_port"]?.int ?? 4455,
            password: authRequired ? (config["server_password"]?.string ?? "") : "")
    }

    /// The local config when enabled and readable, otherwise the manual settings.
    public static func resolve(_ settings: ConnectionSettings) -> OBSEndpoint {
        if settings.useLocalOBSConfig, let local = endpoint() { return local }
        return OBSEndpoint(host: settings.host, port: settings.port, password: PasswordStore.read() ?? "")
    }
}
#endif

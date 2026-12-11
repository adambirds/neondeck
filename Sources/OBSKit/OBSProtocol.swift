import CryptoKit
import Foundation

/// obs-websocket v5 message opcodes.
public enum OBSOpCode: Int, Sendable {
    case hello = 0
    case identify = 1
    case identified = 2
    case reidentify = 3
    case event = 5
    case request = 6
    case requestResponse = 7
}

/// Event categories a client subscribes to when identifying.
public struct EventSubscription: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let general = EventSubscription(rawValue: 1 << 0)
    public static let config = EventSubscription(rawValue: 1 << 1)
    public static let scenes = EventSubscription(rawValue: 1 << 2)
    public static let inputs = EventSubscription(rawValue: 1 << 3)
    public static let transitions = EventSubscription(rawValue: 1 << 4)
    public static let filters = EventSubscription(rawValue: 1 << 5)
    public static let outputs = EventSubscription(rawValue: 1 << 6)
    public static let sceneItems = EventSubscription(rawValue: 1 << 7)
    public static let mediaInputs = EventSubscription(rawValue: 1 << 8)
    public static let vendors = EventSubscription(rawValue: 1 << 9)
    public static let ui = EventSubscription(rawValue: 1 << 10)
    /// Every low-volume category.
    public static let all = EventSubscription(rawValue: 0x7FF)
    /// High-volume: audio levels for every active input, about 20 times a second.
    public static let inputVolumeMeters = EventSubscription(rawValue: 1 << 16)
}

/// Where to reach obs-websocket and how to log in.
public struct OBSEndpoint: Sendable, Equatable, Codable {
    public var host: String
    public var port: Int
    public var password: String

    public init(host: String = "127.0.0.1", port: Int = 4455, password: String = "") {
        self.host = host
        self.port = port
        self.password = password
    }

    public var url: URL? { URL(string: "ws://\(host):\(port)") }
}

public enum OBSConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case failed(String)

    public var isConnected: Bool { self == .connected }
}

public struct OBSEvent: Sendable, Equatable {
    public let type: String
    public let data: JSON

    public init(type: String, data: JSON) {
        self.type = type
        self.data = data
    }
}

public enum OBSError: Error, Sendable, Equatable, LocalizedError {
    case notConnected
    case timedOut(String)
    case requestFailed(requestType: String, code: Int, comment: String)
    case authenticationFailed
    case closed(code: Int)

    /// obs-websocket's status code for "a resource with that name already exists".
    public static let resourceAlreadyExists = 601

    public var errorDescription: String? {
        switch self {
        case .notConnected: return "Not connected to OBS"
        case .timedOut(let type): return "OBS didn't answer \(type) in time"
        case .requestFailed(let type, let code, let comment):
            return comment.isEmpty ? "\(type) failed (code \(code))" : "\(type): \(comment)"
        case .authenticationFailed: return "OBS rejected the WebSocket password"
        case .closed(let code): return "OBS closed the connection (code \(code))"
        }
    }
}

public enum OBSAuth {
    /// The Identify `authentication` string:
    /// base64(sha256(base64(sha256(password + salt)) + challenge)).
    public static func response(password: String, salt: String, challenge: String) -> String {
        let secret = Data(SHA256.hash(data: Data((password + salt).utf8))).base64EncodedString()
        return Data(SHA256.hash(data: Data((secret + challenge).utf8))).base64EncodedString()
    }
}

public enum OBSMessage {
    public static func frame(_ op: OBSOpCode, _ data: JSON) -> JSON {
        ["op": .int(op.rawValue), "d": data]
    }

    public static func identify(hello: JSON, password: String, subscriptions: EventSubscription) -> JSON {
        var d: [String: JSON] = [
            "rpcVersion": .int(hello["rpcVersion"]?.int ?? 1),
            "eventSubscriptions": .int(subscriptions.rawValue),
        ]
        if let auth = hello["authentication"],
            let salt = auth["salt"]?.string,
            let challenge = auth["challenge"]?.string
        {
            d["authentication"] = .string(OBSAuth.response(password: password, salt: salt, challenge: challenge))
        }
        return frame(.identify, .object(d))
    }

    public static func request(type: String, id: String, data: JSON?) -> JSON {
        var d: [String: JSON] = ["requestType": .string(type), "requestId": .string(id)]
        if let data { d["requestData"] = data }
        return frame(.request, .object(d))
    }

    public enum ResponseResult: Equatable, Sendable {
        case success(JSON)
        case failure(OBSError)
    }

    /// Reads a RequestResponse payload (the frame's `d`).
    public static func response(_ d: JSON) -> (id: String, result: ResponseResult)? {
        guard let id = d["requestId"]?.string else { return nil }
        let status = d["requestStatus"]
        if status?["result"]?.bool == true {
            return (id, .success(d["responseData"] ?? .object([:])))
        }
        return (
            id,
            .failure(
                .requestFailed(
                    requestType: d["requestType"]?.string ?? "Request",
                    code: status?["code"]?.int ?? 0,
                    comment: status?["comment"]?.string ?? "")))
    }
}

#if os(macOS)
import DeckCore
import Foundation
import Network
import OBSKit
import TwitchKit

/// A tiny WebSocket server on 127.0.0.1 that pushes overlay text to the OBS
/// browser sources, so edits show up live without refreshing the pages.
/// It only sends; anything clients send is ignored.
@MainActor
public final class OverlayServer: OverlayPublishing {
    public static let defaultPort: UInt16 = 4466

    public private(set) var clientCount = 0
    public var onClientCountChange: ((Int) -> Void)?

    private let port: UInt16
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private var latest: Data?
    private var latestAvatar: Data?
    private var latestCredits: Data?
    /// Other replayable messages, by type (goals, hype, highlight).
    private var latestByType: [String: Data] = [:]
    /// Recent chat, sent to pages as they connect.
    private var chatLog = OverlayChatLog()

    public init(port: UInt16 = OverlayServer.defaultPort) {
        self.port = port
    }

    public func start() throws {
        let params = NWParameters.tcp
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.allowLocalEndpointReuse = true
        // Loopback only: nothing off this Mac can connect.
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        for c in clients.values { c.cancel() }
        clients = [:]
        updateCount()
    }

    public func publish(_ state: OverlayState) {
        guard let data = try? JSONEncoder().encode(OverlayMessage(type: "overlay", data: state)) else { return }
        latest = data
        for c in clients.values { send(data, to: c) }
    }

    /// Sends the avatar's state (many times a second while talking).
    public func publishAvatar(_ state: AvatarState) {
        guard let data = try? JSONEncoder().encode(OverlayMessage(type: "avatar", data: state)) else { return }
        latestAvatar = data
        for c in clients.values { send(data, to: c) }
    }

    /// Sends a Twitch alert once, to the pages open now (not replayed to
    /// pages that connect later).
    public func publishAlert(_ alert: TwitchAlert) {
        guard let data = try? JSONEncoder().encode(OverlayMessage(type: "alert", data: alert)) else { return }
        for c in clients.values { send(data, to: c) }
    }

    /// The Ending scene's credits; replayed to pages that connect later.
    public func publishCredits(_ credits: StreamCredits) {
        guard let data = try? JSONEncoder().encode(OverlayMessage(type: "credits", data: credits)) else { return }
        latestCredits = data
        for c in clients.values { send(data, to: c) }
    }

    public func publishGoals(_ goals: [TwitchGoal]) { replayable("goals", goals) }
    public func publishHype(_ hype: HypeTrain) { replayable("hype", hype) }
    public func publishHighlight(_ highlight: OverlayHighlight) { replayable("highlight", highlight) }
    public func publishChatLive(_ live: Bool) { replayable("chatLive", ChatLive(live: live)) }
    public func publishAway(since: Date?) { replayable("away", Away(since: since)) }

    public func publishChat(_ event: OverlayChatEvent) {
        chatLog.apply(event)
        let data: Data?
        switch event {
        case .message(let m): data = try? JSONEncoder().encode(OverlayMessage(type: "chat", data: m))
        case .deleted(let id): data = try? JSONEncoder().encode(OverlayMessage(type: "chatDelete", data: ["id": id]))
        case .userCleared(let userID):
            data = try? JSONEncoder().encode(OverlayMessage(type: "chatClearUser", data: ["userID": userID]))
        case .cleared: data = try? JSONEncoder().encode(OverlayMessage(type: "chatClear", data: [String: String]()))
        }
        guard let data else { return }
        for c in clients.values { send(data, to: c) }
    }

    /// Sends a message and keeps it for pages that connect later.
    private func replayable(_ type: String, _ payload: some Encodable) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(OverlayMessage(type: type, data: payload)) else { return }
        latestByType[type] = data
        for c in clients.values { send(data, to: c) }
    }

    private func accept(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        clients[key] = connection
        updateCount()
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                switch state {
                case .ready:
                    if let latest = self.latest { self.send(latest, to: connection) }
                    if let avatar = self.latestAvatar { self.send(avatar, to: connection) }
                    if let credits = self.latestCredits { self.send(credits, to: connection) }
                    for data in self.latestByType.values { self.send(data, to: connection) }
                    if let history = try? JSONEncoder().encode(
                        OverlayMessage(type: "chatHistory", data: self.chatLog.messages))
                    {
                        self.send(history, to: connection)
                    }
                case .failed, .cancelled:
                    self.clients.removeValue(forKey: key)
                    self.updateCount()
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
        drain(connection)
    }

    /// Reads (and drops) incoming frames so close frames are processed.
    private func drain(_ connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] _, _, _, error in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                if error != nil {
                    connection.cancel()
                } else {
                    self.drain(connection)
                }
            }
        }
    }

    private func send(_ data: Data, to connection: NWConnection) {
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "overlay", metadata: [meta])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }

    private func updateCount() {
        clientCount = clients.count
        onClientCountChange?(clientCount)
    }
}

/// What the overlay pages receive: {"type":"overlay","data":{...}} for the
/// text, {"type":"avatar","data":{...}} for the avatar and
/// {"type":"alert","data":{...}} for Twitch alerts.
struct OverlayMessage<Payload: Encodable>: Encodable {
    let type: String
    let data: Payload
}

private struct ChatLive: Encodable { let live: Bool }

/// When BRB went live; no "since" when it isn't live.
private struct Away: Encodable { let since: Date? }
#endif

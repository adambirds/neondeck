import Foundation
import OBSKit

/// What the deck cares about from EventSub.
public enum EventSubEvent: Sendable, Equatable {
    case chat(ChatMessage)
    case alert(TwitchAlert)
    case messageDeleted(id: String)
    /// A ban or timeout removed this user's messages.
    case userMessagesCleared(userID: String)
    case chatCleared
    case hypeTrain(HypeTrain)
    case goal(TwitchGoal, ended: Bool)
}

/// One message from the EventSub WebSocket, already understood.
public enum EventSubMessage: Sendable, Equatable {
    case welcome(sessionID: String, keepalive: Int)
    case keepalive
    case reconnect(URL)
    case notification(messageID: String, event: EventSubEvent?)
    case revocation(type: String)
    case unknown
}

/// The EventSub subscriptions NeonDeck makes: type, version, the condition
/// for the broadcaster's user ID, and the scope each needs (nil: none).
public enum EventSubSubscriptions {
    public typealias Subscription = (type: String, version: String, condition: [String: String], scope: String?)

    public static func all(for userID: String) -> [Subscription] {
        let chat = ["broadcaster_user_id": userID, "user_id": userID]
        let channel = ["broadcaster_user_id": userID]
        let subs = "channel:read:subscriptions"
        return [
            ("channel.chat.message", "1", chat, "user:read:chat"),
            ("channel.chat.message_delete", "1", chat, "user:read:chat"),
            ("channel.chat.clear", "1", chat, "user:read:chat"),
            ("channel.chat.clear_user_messages", "1", chat, "user:read:chat"),
            (
                "channel.follow", "2", ["broadcaster_user_id": userID, "moderator_user_id": userID],
                "moderator:read:followers"
            ),
            ("channel.subscribe", "1", channel, subs),
            ("channel.subscription.message", "1", channel, subs),
            ("channel.subscription.gift", "1", channel, subs),
            ("channel.cheer", "1", channel, "bits:read"),
            ("channel.raid", "1", ["to_broadcaster_user_id": userID], nil),
            ("channel.hype_train.begin", "2", channel, "channel:read:hype_train"),
            ("channel.hype_train.progress", "2", channel, "channel:read:hype_train"),
            ("channel.hype_train.end", "2", channel, "channel:read:hype_train"),
            ("channel.goal.begin", "1", channel, "channel:read:goals"),
            ("channel.goal.progress", "1", channel, "channel:read:goals"),
            ("channel.goal.end", "1", channel, "channel:read:goals"),
        ]
    }

    /// The ones a sign-in with these scopes may make.
    public static func allowed(for userID: String, scopes: Set<String>) -> [Subscription] {
        all(for: userID).filter { $0.scope.map(scopes.contains) ?? true }
    }
}

public enum EventSubParser {
    public static func parse(_ text: String, now: Date = Date()) -> EventSubMessage {
        guard let json = try? JSON.parse(Data(text.utf8)) else { return .unknown }
        let meta = json["metadata"]
        let payload = json["payload"]
        switch meta?["message_type"]?.string {
        case "session_welcome":
            guard let id = payload?["session"]?["id"]?.string else { return .unknown }
            return .welcome(sessionID: id, keepalive: payload?["session"]?["keepalive_timeout_seconds"]?.int ?? 10)
        case "session_keepalive":
            return .keepalive
        case "session_reconnect":
            guard let url = payload?["session"]?["reconnect_url"]?.string.flatMap(URL.init(string:)) else {
                return .unknown
            }
            return .reconnect(url)
        case "notification":
            let type = payload?["subscription"]?["type"]?.string ?? ""
            let event = payload?["event"].flatMap { self.event(type: type, $0, now: now) }
            return .notification(messageID: meta?["message_id"]?.string ?? UUID().uuidString, event: event)
        case "revocation":
            return .revocation(type: payload?["subscription"]?["type"]?.string ?? "")
        default:
            return .unknown
        }
    }

    static func event(type: String, _ e: JSON, now: Date) -> EventSubEvent? {
        func name(_ prefix: String = "user") -> String {
            e["\(prefix)_name"]?.string ?? e["\(prefix)_login"]?.string ?? "Someone"
        }
        switch type {
        case "channel.chat.message":
            guard let id = e["message_id"]?.string, let userID = e["chatter_user_id"]?.string else { return nil }
            let login = e["chatter_user_login"]?.string ?? ""
            let parts: [ChatMessage.Part] = (e["message"]?["fragments"]?.array ?? []).compactMap { f in
                let text = f["text"]?.string ?? ""
                switch f["type"]?.string {
                case "emote":
                    if let emoteID = f["emote"]?["id"]?.string { return .emote(name: text, id: emoteID) }
                    return .text(text)
                case "mention": return .mention(text)
                default: return text.isEmpty ? nil : .text(text)
                }
            }
            let color = e["color"]?.string
            return .chat(
                ChatMessage(
                    id: id, userID: userID, login: login, displayName: e["chatter_user_name"]?.string ?? login,
                    color: color?.isEmpty == false ? color : nil,
                    badges: (e["badges"]?.array ?? []).compactMap { $0["set_id"]?.string },
                    parts: parts.isEmpty ? [.text(e["message"]?["text"]?.string ?? "")] : parts, date: now))
        case "channel.chat.message_delete":
            return e["message_id"]?.string.map { .messageDeleted(id: $0) }
        case "channel.chat.clear":
            return .chatCleared
        case "channel.chat.clear_user_messages":
            return e["target_user_id"]?.string.map { .userMessagesCleared(userID: $0) }
        case "channel.follow":
            return .alert(TwitchAlert(kind: .follow, user: name(), date: now))
        case "channel.subscribe":
            // Gifted subs arrive as channel.subscription.gift too: alert once, for the gifter.
            if e["is_gift"]?.bool == true { return nil }
            return .alert(TwitchAlert(kind: .sub, user: name(), tier: e["tier"]?.string ?? "1000", date: now))
        case "channel.subscription.message":
            return .alert(
                TwitchAlert(
                    kind: .resub, user: name(), amount: e["cumulative_months"]?.int ?? 0,
                    tier: e["tier"]?.string ?? "1000", message: e["message"]?["text"]?.string ?? "", date: now))
        case "channel.subscription.gift":
            let anonymous = e["is_anonymous"]?.bool == true
            return .alert(
                TwitchAlert(
                    kind: .giftSub, user: anonymous ? "Anonymous" : name(), amount: e["total"]?.int ?? 1,
                    tier: e["tier"]?.string ?? "1000", date: now))
        case "channel.cheer":
            let anonymous = e["is_anonymous"]?.bool == true
            return .alert(
                TwitchAlert(
                    kind: .cheer, user: anonymous ? "Anonymous" : name(), amount: e["bits"]?.int ?? 0,
                    message: e["message"]?.string ?? "", date: now))
        case "channel.raid":
            return .alert(
                TwitchAlert(kind: .raid, user: name("from_broadcaster_user"), amount: e["viewers"]?.int ?? 0, date: now))
        case "channel.hype_train.begin", "channel.hype_train.progress":
            return .hypeTrain(
                HypeTrain(
                    active: true, level: e["level"]?.int ?? 1, progress: e["progress"]?.int ?? 0,
                    goal: e["goal"]?.int ?? 0, total: e["total"]?.int ?? 0,
                    expiresAt: e["expires_at"]?.string.flatMap(date)))
        case "channel.hype_train.end":
            return .hypeTrain(HypeTrain(active: false, level: e["level"]?.int ?? 0, total: e["total"]?.int ?? 0))
        case "channel.goal.begin", "channel.goal.progress", "channel.goal.end":
            guard let id = e["id"]?.string else { return nil }
            return .goal(
                TwitchGoal(
                    id: id, type: e["type"]?.string ?? "", description: e["description"]?.string ?? "",
                    current: e["current_amount"]?.int ?? 0, target: e["target_amount"]?.int ?? 0),
                ended: type == "channel.goal.end")
        default:
            return nil
        }
    }

    /// Twitch's timestamps, with or without fractional seconds.
    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// A connection to Twitch's EventSub WebSocket. Reconnects by itself, and
/// follows Twitch's reconnect requests without losing subscriptions.
@MainActor
public final class EventSubSocket {
    public enum State: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
    }

    public static let defaultURL = URL(string: "wss://eventsub.wss.twitch.tv/ws")!

    public private(set) var state = State.disconnected {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    public var onEvent: ((EventSubEvent) -> Void)?
    public var onStateChange: ((State) -> Void)?
    /// Called with each new session's ID, to subscribe to events with it.
    /// Not called after a reconnect Twitch asked for: that keeps the
    /// subscriptions.
    public var onSession: ((String) async -> Void)?

    private let url: URL
    private var task: URLSessionWebSocketTask?
    /// The new connection during a Twitch-requested reconnect.
    private var pending: URLSessionWebSocketTask?
    private var wanted = false
    private var keepalive: TimeInterval = 10
    private var lastMessage = Date()
    private var failures = 0
    private var seen: [String] = []
    private var watchdog: Task<Void, Never>?
    private var retry: Task<Void, Never>?

    public init(url: URL = EventSubSocket.defaultURL) {
        self.url = url
    }

    public func connect() {
        wanted = true
        guard state == .disconnected else { return }
        open()
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                if self.state == .connected, Date().timeIntervalSince(self.lastMessage) > self.keepalive + 10 {
                    self.dropped()
                }
            }
        }
    }

    public func disconnect() {
        wanted = false
        watchdog?.cancel()
        retry?.cancel()
        for t in [task, pending] { t?.cancel(with: .normalClosure, reason: nil) }
        task = nil
        pending = nil
        state = .disconnected
    }

    private func open() {
        retry?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        state = .connecting
        t.resume()
        listen(t)
    }

    private func listen(_ t: URLSessionWebSocketTask) {
        Task { [weak self] in
            while true {
                let message: URLSessionWebSocketTask.Message
                do { message = try await t.receive() } catch {
                    self?.failed(t)
                    return
                }
                guard let self, t === self.task || t === self.pending else { return }
                let text: String
                switch message {
                case .string(let s): text = s
                case .data(let d): text = String(decoding: d, as: UTF8.self)
                @unknown default: continue
                }
                self.handle(EventSubParser.parse(text), on: t)
            }
        }
    }

    private func handle(_ message: EventSubMessage, on t: URLSessionWebSocketTask) {
        if t === task { lastMessage = Date() }
        switch message {
        case .welcome(let id, let seconds):
            keepalive = TimeInterval(seconds)
            lastMessage = Date()
            if t === pending {
                task?.cancel(with: .normalClosure, reason: nil)
                task = t
                pending = nil
            } else {
                failures = 0
                state = .connected
                if let onSession { Task { await onSession(id) } }
            }
        case .reconnect(let next):
            pending?.cancel()
            let p = URLSession.shared.webSocketTask(with: next)
            pending = p
            p.resume()
            listen(p)
        case .notification(let id, let event):
            guard !seen.contains(id) else { return }
            seen.append(id)
            if seen.count > 200 { seen.removeFirst(100) }
            if let event { onEvent?(event) }
        case .keepalive, .revocation, .unknown:
            break
        }
    }

    private func failed(_ t: URLSessionWebSocketTask) {
        if t === pending {
            pending = nil
        } else if t === task {
            dropped()
        }
    }

    /// The connection died: try again with back-off, as a new session.
    private func dropped() {
        task?.cancel()
        task = nil
        guard wanted else {
            state = .disconnected
            return
        }
        state = .connecting
        failures += 1
        let delay = min(pow(2, Double(min(failures, 6))), 60)
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.wanted else { return }
            self.open()
        }
    }
}

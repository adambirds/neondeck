import Foundation
import OBSKit

/// Sends HTTP requests. Tests swap in a fake.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TwitchError.badResponse }
        return (data, http)
    }
}

/// Talks to Twitch: device-code sign-in (for a public client, so no secret)
/// and the Helix API calls the deck uses.
@MainActor
public final class TwitchClient {
    public var clientID: String
    public private(set) var tokens: TwitchTokens?
    /// Called whenever tokens change (sign-in, refresh, sign-out), to save them.
    public var onTokensChanged: ((TwitchTokens?) -> Void)?

    private let transport: HTTPTransport
    /// The refresh in flight, if any.
    private var refreshing: Task<Void, Error>?
    private let now: @Sendable () -> Date
    private static let idBase = "https://id.twitch.tv/oauth2"
    private static let apiBase = "https://api.twitch.tv/helix"

    public init(
        clientID: String, tokens: TwitchTokens? = nil, transport: HTTPTransport = URLSessionTransport(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.clientID = clientID
        self.tokens = tokens
        self.transport = transport
        self.now = now
    }

    public var isSignedIn: Bool { tokens != nil }

    // MARK: - Sign-in

    public func startDeviceFlow() async throws -> DeviceCode {
        let r = try await form("/device", ["client_id": clientID, "scopes": TwitchScopes.all.joined(separator: " ")])
        guard let device = r["device_code"]?.string, let user = r["user_code"]?.string,
            let uri = r["verification_uri"]?.string, let url = URL(string: uri)
        else { throw TwitchError.badResponse }
        return DeviceCode(
            deviceCode: device, userCode: user, verificationURL: url, interval: r["interval"]?.int ?? 5,
            expiresAt: now().addingTimeInterval(Double(r["expires_in"]?.int ?? 1800)))
    }

    /// Asks once whether the user has approved the code. Throws
    /// `.authorizationPending` until they have.
    public func pollDeviceToken(_ code: DeviceCode) async throws {
        if now() > code.expiresAt { throw TwitchError.signInExpired }
        do {
            let r = try await form(
                "/token",
                [
                    "client_id": clientID, "scopes": TwitchScopes.all.joined(separator: " "),
                    "device_code": code.deviceCode, "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                ])
            try store(r)
        } catch TwitchError.http(let status, let message) where status == 400 {
            if message.contains("pending") { throw TwitchError.authorizationPending }
            if message.contains("slow") { throw TwitchError.slowDown }
            if message.contains("invalid device code") || message.contains("expired") { throw TwitchError.signInExpired }
            throw TwitchError.http(status: status, message: message)
        }
    }

    /// Swaps the refresh token for new tokens. Public clients' refresh
    /// tokens work once and last 30 days, so concurrent callers share one
    /// refresh instead of each spending the same token.
    public func refresh() async throws {
        if let refreshing { return try await refreshing.value }
        let task = Task { try await self.refreshOnce() }
        refreshing = task
        defer { refreshing = nil }
        try await task.value
    }

    private func refreshOnce() async throws {
        guard let tokens else { throw TwitchError.notSignedIn }
        do {
            let r = try await form(
                "/token", ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": tokens.refresh])
            try store(r)
        } catch TwitchError.http(let status, _) where status == 400 || status == 401 {
            // Another refresh may have replaced the tokens while this one ran.
            if self.tokens?.refresh != tokens.refresh { return }
            setTokens(nil)
            throw TwitchError.notSignedIn
        }
    }

    /// Checks the access token is still good (Twitch asks apps to do this
    /// hourly). Returns the scopes the sign-in has.
    @discardableResult
    public func validate() async throws -> [String] {
        guard let tokens else { throw TwitchError.notSignedIn }
        var request = URLRequest(url: URL(string: Self.idBase + "/validate")!)
        request.setValue("OAuth \(tokens.access)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.send(request)
        if response.statusCode == 401 {
            try await refresh()
            return try await validate()
        }
        return ((try? JSON.parse(data))?["scopes"]?.array ?? []).compactMap(\.string)
    }

    public func signOut() async {
        if let tokens {
            _ = try? await form("/revoke", ["client_id": clientID, "token": tokens.access])
        }
        setTokens(nil)
    }

    public func setTokens(_ new: TwitchTokens?) {
        tokens = new
        onTokensChanged?(new)
    }

    private func store(_ r: JSON) throws {
        guard let access = r["access_token"]?.string, let refresh = r["refresh_token"]?.string else {
            throw TwitchError.badResponse
        }
        setTokens(TwitchTokens(access: access, refresh: refresh))
    }

    private func form(_ path: String, _ fields: [String: String]) async throws -> JSON {
        guard !clientID.isEmpty else { throw TwitchError.noClientID }
        var request = URLRequest(url: URL(string: Self.idBase + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(fields).utf8)
        let (data, response) = try await transport.send(request)
        let body = (try? JSON.parse(data)) ?? .null
        guard (200..<300).contains(response.statusCode) else {
            throw TwitchError.http(status: response.statusCode, message: body["message"]?.string ?? "")
        }
        return body
    }

    static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    // MARK: - Helix

    /// Calls a Helix endpoint, refreshing the token once if it has expired.
    public func helix(
        _ method: String, _ path: String, query: [(String, String)] = [], body: JSON? = nil
    ) async throws -> JSON {
        let used = tokens?.access
        do {
            return try await helixOnce(method, path, query: query, body: body)
        } catch TwitchError.http(let status, _) where status == 401 {
            // Another call may already have refreshed while this one ran.
            if tokens?.access == used { try await refresh() }
            return try await helixOnce(method, path, query: query, body: body)
        }
    }

    private func helixOnce(_ method: String, _ path: String, query: [(String, String)], body: JSON?) async throws -> JSON {
        guard !clientID.isEmpty else { throw TwitchError.noClientID }
        guard let tokens else { throw TwitchError.notSignedIn }
        var components = URLComponents(string: Self.apiBase + path)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(tokens.access)", forHTTPHeaderField: "Authorization")
        request.setValue(clientID, forHTTPHeaderField: "Client-Id")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(try body.encodedString().utf8)
        }
        let (data, response) = try await transport.send(request)
        let json = data.isEmpty ? JSON.null : ((try? JSON.parse(data)) ?? .null)
        guard (200..<300).contains(response.statusCode) else {
            throw TwitchError.http(status: response.statusCode, message: json["message"]?.string ?? "")
        }
        return json
    }

    // MARK: - Calls

    public func me() async throws -> TwitchUser {
        guard let user = Self.user(try await helix("GET", "/users")["data"]?[0]) else { throw TwitchError.badResponse }
        return user
    }

    public func user(login: String) async throws -> TwitchUser {
        let name = login.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        guard let user = Self.user(try await helix("GET", "/users", query: [("login", name.lowercased())])["data"]?[0])
        else { throw TwitchError.userNotFound(name) }
        return user
    }

    static func user(_ j: JSON?) -> TwitchUser? {
        guard let j, let id = j["id"]?.string, let login = j["login"]?.string else { return nil }
        return TwitchUser(id: id, login: login, displayName: j["display_name"]?.string ?? login)
    }

    public func channel(_ broadcasterID: String) async throws -> ChannelInfo {
        guard let c = try await helix("GET", "/channels", query: [("broadcaster_id", broadcasterID)])["data"]?[0] else {
            throw TwitchError.badResponse
        }
        return Self.channel(c)
    }

    static func channel(_ c: JSON) -> ChannelInfo {
        let gameID = c["game_id"]?.string ?? ""
        return ChannelInfo(
            title: c["title"]?.string ?? "",
            category: gameID.isEmpty ? nil : TwitchCategory(id: gameID, name: c["game_name"]?.string ?? ""),
            tags: (c["tags"]?.array ?? []).compactMap(\.string),
            labels: Set((c["content_classification_labels"]?.array ?? []).compactMap(\.string)))
    }

    /// Sends only what changed between `old` and `new`.
    public func updateChannel(_ broadcasterID: String, from old: ChannelInfo, to new: ChannelInfo) async throws {
        guard let body = Self.channelPatch(from: old, to: new) else { return }
        _ = try await helix("PATCH", "/channels", query: [("broadcaster_id", broadcasterID)], body: body)
    }

    static func channelPatch(from old: ChannelInfo, to new: ChannelInfo) -> JSON? {
        var body: [String: JSON] = [:]
        if new.title != old.title { body["title"] = .string(new.title) }
        if new.category?.id != old.category?.id { body["game_id"] = .string(new.category?.id ?? "0") }
        if new.tags != old.tags { body["tags"] = .array(new.tags.map(JSON.string)) }
        let changed = ContentLabel.allCases.filter { new.labels.contains($0.rawValue) != old.labels.contains($0.rawValue) }
        if !changed.isEmpty {
            body["content_classification_labels"] = .array(
                changed.map { ["id": .string($0.rawValue), "is_enabled": .bool(new.labels.contains($0.rawValue))] })
        }
        return body.isEmpty ? nil : .object(body)
    }

    public func searchCategories(_ text: String) async throws -> [TwitchCategory] {
        let r = try await helix("GET", "/search/categories", query: [("query", text), ("first", "12")])
        return (r["data"]?.array ?? []).compactMap { c in
            guard let id = c["id"]?.string, let name = c["name"]?.string else { return nil }
            return TwitchCategory(id: id, name: name, boxArtURL: c["box_art_url"]?.string)
        }
    }

    /// The live stream, or nil when the channel is offline.
    public func liveStream(_ userID: String) async throws -> LiveStream? {
        guard let d = try await helix("GET", "/streams", query: [("user_id", userID)])["data"]?[0],
            let id = d["id"]?.string
        else { return nil }
        let started = d["started_at"]?.string.flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
        return LiveStream(id: id, startedAt: started, viewers: d["viewer_count"]?.int ?? 0)
    }

    public func followerCount(_ broadcasterID: String) async throws -> Int {
        try await helix("GET", "/channels/followers", query: [("broadcaster_id", broadcasterID), ("first", "1")])["total"]?
            .int ?? 0
    }

    public func goals(_ broadcasterID: String) async throws -> [TwitchGoal] {
        let r = try await helix("GET", "/goals", query: [("broadcaster_id", broadcasterID)])
        return (r["data"]?.array ?? []).compactMap { g in
            guard let id = g["id"]?.string else { return nil }
            return TwitchGoal(
                id: id, type: g["type"]?.string ?? "", description: g["description"]?.string ?? "",
                current: g["current_amount"]?.int ?? 0, target: g["target_amount"]?.int ?? 0)
        }
    }

    /// Marks this moment in the stream's VOD. Only works while live.
    public func createMarker(_ userID: String, description: String) async throws {
        var body: [String: JSON] = ["user_id": .string(userID)]
        if !description.isEmpty { body["description"] = .string(String(description.prefix(140))) }
        _ = try await helix("POST", "/streams/markers", body: .object(body))
    }

    /// Clips the last moments of the live stream. Returns the clip's edit page.
    public func createClip(_ broadcasterID: String) async throws -> URL? {
        let r = try await helix("POST", "/clips", query: [("broadcaster_id", broadcasterID)])
        return r["data"]?[0]?["edit_url"]?.string.flatMap(URL.init(string:))
    }

    public func startCommercial(_ broadcasterID: String, length: Int) async throws -> CommercialResult {
        let r = try await helix(
            "POST", "/channels/commercial", body: ["broadcaster_id": .string(broadcasterID), "length": .int(length)])
        let d = r["data"]?[0]
        return CommercialResult(length: d?["length"]?.int ?? length, retryAfter: d?["retry_after"]?.int ?? 0)
    }

    public func startRaid(from broadcasterID: String, to targetID: String) async throws {
        _ = try await helix(
            "POST", "/raids", query: [("from_broadcaster_id", broadcasterID), ("to_broadcaster_id", targetID)])
    }

    public func cancelRaid(_ broadcasterID: String) async throws {
        _ = try await helix("DELETE", "/raids", query: [("broadcaster_id", broadcasterID)])
    }

    public func shoutout(from broadcasterID: String, to targetID: String) async throws {
        _ = try await helix(
            "POST", "/chat/shoutouts",
            query: [
                ("from_broadcaster_id", broadcasterID), ("to_broadcaster_id", targetID),
                ("moderator_id", broadcasterID),
            ])
    }

    /// Colours: primary, blue, green, orange or purple.
    public func announce(_ broadcasterID: String, message: String, color: String) async throws {
        _ = try await helix(
            "POST", "/chat/announcements", query: [("broadcaster_id", broadcasterID), ("moderator_id", broadcasterID)],
            body: ["message": .string(String(message.prefix(500))), "color": .string(color)])
    }

    // MARK: - Chat and EventSub

    /// Subscribes the EventSub WebSocket session to one event type.
    public func subscribe(_ type: String, version: String, condition: [String: String], sessionID: String) async throws {
        let body: JSON = [
            "type": .string(type), "version": .string(version),
            "condition": .object(condition.mapValues(JSON.string)),
            "transport": ["method": "websocket", "session_id": .string(sessionID)],
        ]
        _ = try await helix("POST", "/eventsub/subscriptions", body: body)
    }

    /// Everyone connected to chat (needs moderator:read:chatters). Twitch
    /// lists up to 1000 a page.
    public func chatters(_ broadcasterID: String) async throws -> [Chatter] {
        var out: [Chatter] = []
        var cursor: String?
        repeat {
            var query = [("broadcaster_id", broadcasterID), ("moderator_id", broadcasterID), ("first", "1000")]
            if let cursor { query.append(("after", cursor)) }
            let r = try await helix("GET", "/chat/chatters", query: query)
            out += (r["data"]?.array ?? []).compactMap { c in
                guard let id = c["user_id"]?.string, let login = c["user_login"]?.string else { return nil }
                return Chatter(id: id, login: login, displayName: c["user_name"]?.string ?? login)
            }
            cursor = r["pagination"]?["cursor"]?.string
        } while cursor != nil && out.count < 5000
        return out
    }

    /// Sends a chat message as the signed-in user.
    public func sendChat(_ broadcasterID: String, sender: String, message: String) async throws {
        let r = try await helix(
            "POST", "/chat/messages",
            body: [
                "broadcaster_id": .string(broadcasterID), "sender_id": .string(sender),
                "message": .string(String(message.prefix(500))),
            ])
        if r["data"]?[0]?["is_sent"]?.bool == false {
            let reason = r["data"]?[0]?["drop_reason"]?["message"]?.string ?? "Twitch didn't send it"
            throw TwitchError.http(status: 200, message: reason)
        }
    }

    // MARK: - Moderation

    public func deleteChatMessage(_ broadcasterID: String, messageID: String) async throws {
        _ = try await helix(
            "DELETE", "/moderation/chat",
            query: [("broadcaster_id", broadcasterID), ("moderator_id", broadcasterID), ("message_id", messageID)])
    }

    /// Bans a user, or times them out for `seconds` (1 to 1,209,600).
    public func ban(_ broadcasterID: String, userID: String, seconds: Int? = nil, reason: String = "") async throws {
        var data: [String: JSON] = ["user_id": .string(userID)]
        if let seconds { data["duration"] = .int(seconds) }
        if !reason.isEmpty { data["reason"] = .string(String(reason.prefix(500))) }
        _ = try await helix(
            "POST", "/moderation/bans", query: [("broadcaster_id", broadcasterID), ("moderator_id", broadcasterID)],
            body: ["data": .object(data)])
    }
}

import Foundation
import OBSKit
import Testing

@testable import TwitchKit

/// Answers requests from a queue of canned responses and records them.
actor FakeTransport: HTTPTransport {
    private var responses: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) { self.responses = responses }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (status, body) = responses.isEmpty ? (500, "{}") : responses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

private func body(_ request: URLRequest) -> String {
    request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
}

@MainActor
@Suite struct TwitchClientTests {
    @Test func formEncodingEscapesScopes() {
        #expect(TwitchClient.formEncode(["b": "a b:c", "a": "1"]) == "a=1&b=a%20b%3Ac")
    }

    @Test func deviceFlowWaitsThenStoresTokens() async throws {
        let fake = FakeTransport([
            (200, #"{"device_code":"dev","user_code":"ABCD1234","verification_uri":"https://www.twitch.tv/activate?device-code=ABCD1234","interval":5,"expires_in":1800}"#),
            (400, #"{"status":400,"message":"authorization_pending"}"#),
            (200, #"{"access_token":"acc","refresh_token":"ref","expires_in":14000,"scope":[],"token_type":"bearer"}"#),
        ])
        let client = TwitchClient(clientID: "cid", transport: fake)
        var saved: TwitchTokens?
        client.onTokensChanged = { saved = $0 }

        let code = try await client.startDeviceFlow()
        #expect(code.userCode == "ABCD1234")
        #expect(code.interval == 5)
        await #expect(throws: TwitchError.authorizationPending) { try await client.pollDeviceToken(code) }
        try await client.pollDeviceToken(code)
        #expect(saved == TwitchTokens(access: "acc", refresh: "ref"))

        let requests = await fake.requests
        #expect(requests[0].url?.absoluteString == "https://id.twitch.tv/oauth2/device")
        #expect(body(requests[0]).contains("scopes=channel%3Amanage%3Abroadcast%20clips%3Aedit"))
        #expect(body(requests[2]).contains("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code"))
    }

    @Test func expiredAccessTokenIsRefreshedOnce() async throws {
        let fake = FakeTransport([
            (401, #"{"message":"Invalid OAuth token"}"#),
            (200, #"{"access_token":"new","refresh_token":"ref2"}"#),
            (200, #"{"data":[{"id":"42","login":"someone","display_name":"Someone"}]}"#),
        ])
        let client = TwitchClient(clientID: "cid", tokens: TwitchTokens(access: "old", refresh: "ref"), transport: fake)
        let me = try await client.me()
        #expect(me == TwitchUser(id: "42", login: "someone", displayName: "Someone"))
        let requests = await fake.requests
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer old")
        #expect(requests[0].value(forHTTPHeaderField: "Client-Id") == "cid")
        #expect(body(requests[1]).contains("grant_type=refresh_token"))
        #expect(requests[2].value(forHTTPHeaderField: "Authorization") == "Bearer new")
    }

    @Test func failedRefreshSignsOut() async {
        let fake = FakeTransport([(401, "{}"), (400, #"{"message":"Invalid refresh token"}"#)])
        let client = TwitchClient(clientID: "cid", tokens: TwitchTokens(access: "a", refresh: "r"), transport: fake)
        await #expect(throws: TwitchError.notSignedIn) { _ = try await client.me() }
        #expect(!client.isSignedIn)
    }

    @Test func noClientIDIsReported() async {
        let client = TwitchClient(clientID: "", transport: FakeTransport([]))
        await #expect(throws: TwitchError.noClientID) { _ = try await client.startDeviceFlow() }
    }

    @Test func channelParses() throws {
        let json = try JSON.parse(
            #"{"title":"Building a deck","game_id":"1469308723","game_name":"Software and Game Development","tags":["English","Swift"],"content_classification_labels":["Gambling"]}"#)
        let info = TwitchClient.channel(json)
        #expect(info.title == "Building a deck")
        #expect(info.category == TwitchCategory(id: "1469308723", name: "Software and Game Development"))
        #expect(info.tags == ["English", "Swift"])
        #expect(info.labels == ["Gambling"])
    }

    @Test func channelPatchSendsOnlyChanges() {
        let old = ChannelInfo(title: "A", category: TwitchCategory(id: "1", name: "X"), tags: ["One"], labels: ["Gambling"])
        #expect(TwitchClient.channelPatch(from: old, to: old) == nil)

        var new = old
        new.title = "B"
        #expect(TwitchClient.channelPatch(from: old, to: new) == ["title": "B"])

        new = old
        new.category = nil
        new.labels = ["ProfanityVulgarity"]
        let patch = TwitchClient.channelPatch(from: old, to: new)
        #expect(patch?["game_id"] == "0")
        let labels = patch?["content_classification_labels"]?.array ?? []
        #expect(labels.count == 2)
        #expect(labels.contains(["id": "Gambling", "is_enabled": false]))
        #expect(labels.contains(["id": "ProfanityVulgarity", "is_enabled": true]))
    }

    @Test func offlineChannelHasNoViewerCount() async throws {
        let fake = FakeTransport([
            (200, #"{"data":[]}"#),
            (200, #"{"data":[{"id":"s9","viewer_count":17,"started_at":"2026-12-12T20:00:00Z"}]}"#),
        ])
        let client = TwitchClient(clientID: "cid", tokens: TwitchTokens(access: "a", refresh: "r"), transport: fake)
        #expect(try await client.liveStream("42") == nil)
        let live = try await client.liveStream("42")
        #expect(live?.id == "s9")
        #expect(live?.viewers == 17)
        #expect(live?.startedAt == ISO8601DateFormatter().date(from: "2026-12-12T20:00:00Z"))
    }

    @Test func unknownRaidTargetIsReported() async {
        let fake = FakeTransport([(200, #"{"data":[]}"#)])
        let client = TwitchClient(clientID: "cid", tokens: TwitchTokens(access: "a", refresh: "r"), transport: fake)
        await #expect(throws: TwitchError.userNotFound("nobody")) { _ = try await client.user(login: "@nobody") }
    }
}

@Suite struct TwitchModelTests {
    @Test func tagsAreCleaned() {
        #expect(TwitchTags.clean("Game Dev!") == "GameDev")
        #expect(TwitchTags.clean("!!!") == nil)
        #expect(TwitchTags.clean(String(repeating: "a", count: 30))?.count == 25)
        #expect(TwitchTags.parse("Swift, macOS  OBS,,") == ["Swift", "macOS", "OBS"])
    }

    @Test func goalProgressIsCapped() {
        #expect(TwitchGoal(id: "g", type: "follower", description: "", current: 30, target: 20).progress == 1)
        #expect(TwitchGoal(id: "g", type: "follower", description: "", current: 5, target: 20).progress == 0.25)
        #expect(TwitchGoal(id: "g", type: "subscription_count", description: "", current: 1, target: 0).typeName == "Subs")
    }
}

@Suite struct EventSubParserTests {
    private func notification(_ type: String, _ event: String, id: String = "m1") -> String {
        #"{"metadata":{"message_id":"\#(id)","message_type":"notification"},"payload":{"subscription":{"type":"\#(type)"},"event":\#(event)}}"#
    }

    @Test func welcomeKeepaliveAndReconnect() {
        #expect(
            EventSubParser.parse(
                #"{"metadata":{"message_type":"session_welcome"},"payload":{"session":{"id":"s1","keepalive_timeout_seconds":10}}}"#)
                == .welcome(sessionID: "s1", keepalive: 10))
        #expect(EventSubParser.parse(#"{"metadata":{"message_type":"session_keepalive"},"payload":{}}"#) == .keepalive)
        #expect(
            EventSubParser.parse(
                #"{"metadata":{"message_type":"session_reconnect"},"payload":{"session":{"reconnect_url":"wss://x.example/ws"}}}"#)
                == .reconnect(URL(string: "wss://x.example/ws")!))
        #expect(EventSubParser.parse("not json") == .unknown)
    }

    @Test func chatMessageKeepsEmotesMentionsAndBadges() {
        let date = Date(timeIntervalSince1970: 0)
        let text = notification(
            "channel.chat.message",
            ##"{"message_id":"abc","chatter_user_id":"9","chatter_user_login":"viewer","chatter_user_name":"Viewer","color":"#1E90FF","badges":[{"set_id":"moderator","id":"1"}],"message":{"text":"hi @adam Kappa","fragments":[{"type":"text","text":"hi "},{"type":"mention","text":"@adam"},{"type":"text","text":" "},{"type":"emote","text":"Kappa","emote":{"id":"25"}}]}}"##
        )
        guard case .notification("m1", .chat(let m)) = EventSubParser.parse(text, now: date) else {
            Issue.record("not a chat message")
            return
        }
        #expect(m.id == "abc")
        #expect(m.displayName == "Viewer")
        #expect(m.color == "#1E90FF")
        #expect(m.badges == ["moderator"])
        #expect(m.parts == [.text("hi "), .mention("@adam"), .text(" "), .emote(name: "Kappa", id: "25")])
        #expect(m.text == "hi @adam Kappa")
    }

    private func alert(_ type: String, _ event: String) -> TwitchAlert? {
        if case .notification(_, .alert(let a)) = EventSubParser.parse(notification(type, event)) { return a }
        return nil
    }

    @Test func alertsFromEachEventType() {
        #expect(alert("channel.follow", #"{"user_name":"Fan"}"#)?.summary == "Fan followed")
        #expect(alert("channel.subscribe", #"{"user_name":"Sub","tier":"2000","is_gift":false}"#)?.summary
            == "Sub subscribed (tier 2)")
        #expect(alert("channel.subscribe", #"{"user_name":"Giftee","tier":"1000","is_gift":true}"#) == nil)
        let resub = alert(
            "channel.subscription.message",
            #"{"user_name":"Old","tier":"1000","cumulative_months":7,"message":{"text":"still here"}}"#)
        #expect(resub?.summary == "Old resubscribed for 7 months")
        #expect(resub?.message == "still here")
        #expect(alert("channel.subscription.gift", #"{"user_name":null,"total":5,"tier":"1000","is_anonymous":true}"#)?
            .summary == "Anonymous gifted 5 subs")
        #expect(alert("channel.cheer", #"{"user_name":"Rich","bits":100,"message":"cheer100 gg","is_anonymous":false}"#)?
            .summary == "Rich cheered 100 bits")
        #expect(alert("channel.raid", #"{"from_broadcaster_user_name":"Friend","viewers":12}"#)?.summary
            == "Friend is raiding with 12 viewers")
    }

    @Test func deletesAndClears() {
        #expect(
            EventSubParser.parse(notification("channel.chat.message_delete", #"{"message_id":"abc"}"#))
                == .notification(messageID: "m1", event: .messageDeleted(id: "abc")))
        #expect(
            EventSubParser.parse(notification("channel.chat.clear", "{}"))
                == .notification(messageID: "m1", event: .chatCleared))
        #expect(
            EventSubParser.parse(
                notification("channel.chat.clear_user_messages", #"{"target_user_id":"42","target_user_login":"spam"}"#))
                == .notification(messageID: "m1", event: .userMessagesCleared(userID: "42")))
    }

    @Test func subscriptionsCoverChatAndAlerts() {
        let types = EventSubSubscriptions.all(for: "1").map(\.type)
        #expect(types.contains("channel.chat.message"))
        #expect(types.contains("channel.raid"))
        #expect(EventSubSubscriptions.all(for: "1").first { $0.type == "channel.raid" }?.condition
            == ["to_broadcaster_user_id": "1"])
        // An older sign-in still gets chat, follows and raids.
        let older = EventSubSubscriptions.allowed(for: "1", scopes: ["user:read:chat", "moderator:read:followers"])
            .map(\.type)
        #expect(older.contains("channel.chat.message") && older.contains("channel.follow") && older.contains("channel.raid"))
        #expect(!older.contains("channel.cheer") && !older.contains("channel.hype_train.begin"))
    }
}

@Suite struct HypeAndGoalTests {
    private func note(_ type: String, _ event: String) -> EventSubEvent? {
        let text = #"{"metadata":{"message_id":"x","message_type":"notification"},"payload":{"subscription":{"type":"\#(type)"},"event":\#(event)}}"#
        if case .notification(_, let e) = EventSubParser.parse(text) { return e }
        return nil
    }

    @Test func hypeTrainProgressAndEnd() {
        let progress = note(
            "channel.hype_train.progress",
            #"{"level":2,"progress":300,"goal":1000,"total":1500,"expires_at":"2026-12-13T01:00:00.123Z"}"#)
        guard case .hypeTrain(let t) = progress else {
            Issue.record("no train")
            return
        }
        #expect(t.active && t.level == 2 && t.progress == 300 && t.goal == 1000)
        #expect(t.expiresAt != nil)
        #expect(note("channel.hype_train.end", #"{"level":3,"total":2000}"#) == .hypeTrain(HypeTrain(active: false, level: 3, total: 2000)))
    }

    @Test func goalsUpdateAndEnd() {
        let g = TwitchGoal(id: "g1", type: "follower", description: "200 follows", current: 150, target: 200)
        #expect(
            note("channel.goal.progress", #"{"id":"g1","type":"follower","description":"200 follows","current_amount":150,"target_amount":200}"#)
                == .goal(g, ended: false))
        #expect(
            note("channel.goal.end", #"{"id":"g1","type":"follower","description":"200 follows","current_amount":150,"target_amount":200}"#)
                == .goal(g, ended: true))
    }

    @Test func overlayChatFlattensParts() {
        let m = ChatMessage(id: "1", userID: "2", login: "a", displayName: "A", parts: [.text("hi "), .emote(name: "Kappa", id: "25")])
        let o = OverlayChat(m)
        #expect(o.parts.map(\.type) == ["text", "emote"])
        #expect(o.parts[1].emote == "25")
    }
}

/// Answers by path: Helix calls fail with 401 until the token is refreshed.
actor RefreshRouter: HTTPTransport {
    private(set) var refreshes = 0

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        func reply(_ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        if url.path.hasSuffix("/token") {
            refreshes += 1
            try await Task.sleep(for: .milliseconds(20))
            return refreshes == 1
                ? reply(200, #"{"access_token":"new","refresh_token":"r2"}"#)
                : reply(400, #"{"message":"Invalid refresh token"}"#)
        }
        let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
        return auth == "Bearer new" ? reply(200, #"{"data":[]}"#) : reply(401, #"{"message":"invalid token"}"#)
    }
}

@MainActor
@Suite struct RefreshTests {
    @Test func concurrentCallsShareOneRefresh() async throws {
        let router = RefreshRouter()
        let client = TwitchClient(clientID: "cid", tokens: TwitchTokens(access: "old", refresh: "r1"), transport: router)
        async let a = client.helix("GET", "/streams")
        async let b = client.helix("GET", "/users")
        async let c = client.helix("GET", "/goals")
        _ = try await (a, b, c)
        #expect(await router.refreshes == 1)
        #expect(client.tokens == TwitchTokens(access: "new", refresh: "r2"))
    }
}

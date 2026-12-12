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
        let fake = FakeTransport([(200, #"{"data":[]}"#), (200, #"{"data":[{"viewer_count":17}]}"#)])
        let client = TwitchClient(clientID: "cid", tokens: TwitchTokens(access: "a", refresh: "r"), transport: fake)
        #expect(try await client.viewerCount("42") == nil)
        #expect(try await client.viewerCount("42") == 17)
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

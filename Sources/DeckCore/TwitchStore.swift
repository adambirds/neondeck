import Foundation
import Observation
import TwitchKit

/// A saved title, category and tags to apply in one go.
public struct TwitchPreset: Codable, Sendable, Hashable, Identifiable {
    public var id = UUID()
    public var name: String
    public var title: String
    public var category: TwitchCategory?
    public var tags: [String]
    /// Offer this preset when OBS switches to this scene.
    public var scene: String?

    public init(name: String, title: String, category: TwitchCategory?, tags: [String], scene: String? = nil) {
        self.name = name
        self.title = title
        self.category = category
        self.tags = tags
        self.scene = scene
    }

    /// The channel info with this preset's fields applied (labels kept).
    public func applied(to info: ChannelInfo) -> ChannelInfo {
        var out = info
        out.title = title
        out.category = category
        out.tags = tags
        return out
    }

    public func matches(_ info: ChannelInfo) -> Bool {
        info.title == title && info.category?.id == category?.id && info.tags == tags
    }
}

public struct TwitchSettings: Codable, Sendable, Equatable {
    /// From the user's own app at dev.twitch.tv (a public client).
    public var clientID = ""
    public var presets: [TwitchPreset] = []
    /// Offer a preset when OBS switches to its scene.
    public var offerPresetOnScene = true
    /// Copy the category into the overlays' "Now playing" when it changes.
    public var syncNowPlaying = true
    /// Play a sound when a chat message arrives.
    public var chatSound = true
    /// A macOS system sound: Pop, Ping, Glass, Tink and so on.
    public var chatSoundName = "Pop"
    /// Send follows, subs, cheers and raids to the alerts overlay.
    public var alertsOnStream = true

    public init() {}

    public static let chatSounds = ["Pop", "Ping", "Glass", "Tink", "Purr", "Bottle", "Frog", "Hero", "Morse", "Submarine"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TwitchSettings()
        clientID = try c.decodeIfPresent(String.self, forKey: .clientID) ?? d.clientID
        presets = try c.decodeIfPresent([TwitchPreset].self, forKey: .presets) ?? d.presets
        offerPresetOnScene = try c.decodeIfPresent(Bool.self, forKey: .offerPresetOnScene) ?? d.offerPresetOnScene
        syncNowPlaying = try c.decodeIfPresent(Bool.self, forKey: .syncNowPlaying) ?? d.syncNowPlaying
        chatSound = try c.decodeIfPresent(Bool.self, forKey: .chatSound) ?? d.chatSound
        chatSoundName = try c.decodeIfPresent(String.self, forKey: .chatSoundName) ?? d.chatSoundName
        alertsOnStream = try c.decodeIfPresent(Bool.self, forKey: .alertsOnStream) ?? d.alertsOnStream
    }
}

/// A line in the deck's chat: a message, or an alert shown among them.
public enum ChatFeedItem: Sendable, Hashable, Identifiable {
    case message(ChatMessage)
    case alert(TwitchAlert, test: Bool)

    public var id: String {
        switch self {
        case .message(let m): return m.id
        case .alert(let a, _): return a.id
        }
    }
}

/// The deck's Twitch side: sign-in, channel info, presets, stats and quick actions.
@MainActor
@Observable
public final class TwitchStore {
    public enum Auth: Equatable {
        case signedOut
        case connecting
        case waitingForApproval(DeviceCode)
        case signedIn(TwitchUser)
    }

    public private(set) var auth = Auth.signedOut
    public private(set) var channel: ChannelInfo?
    /// Viewers now; nil while offline.
    public private(set) var viewers: Int?
    public private(set) var followers: Int?
    public private(set) var goals: [TwitchGoal] = []
    public private(set) var settings: TwitchSettings
    /// A preset offered because OBS switched to its scene.
    public private(set) var presetOffer: TwitchPreset?
    public private(set) var lastClipURL: URL?
    public private(set) var raidTarget: String?
    public private(set) var busy: Set<String> = []
    /// Chat and alerts, oldest first.
    public private(set) var feed: [ChatFeedItem] = []
    /// Who's in chat, refreshed every 30 seconds.
    public private(set) var chatters: [Chatter] = []
    public private(set) var chatState = EventSubSocket.State.disconnected
    /// The saved sign-in predates chat and alerts: signing in again adds them.
    public private(set) var needsReauth = false
    /// The hype train, while one runs.
    public private(set) var hypeTrain = HypeTrain.idle
    /// The chat message shown big on stream.
    public private(set) var highlighted: ChatMessage?
    @ObservationIgnored private var highlightTask: Task<Void, Never>?
    /// Seconds a highlighted message stays on stream.
    public static let highlightSeconds = 20
    /// Plays the chat sound. The Mac app sets this.
    @ObservationIgnored public var playSound: ((String) -> Void)?
    @ObservationIgnored private let eventSub = EventSubSocket()
    @ObservationIgnored private var lastSound = Date.distantPast
    public static let feedLimit = 300

    @ObservationIgnored public weak var deck: DeckStore? {
        didSet {
            publishCredits()
            publishWidgets()
        }
    }
    /// This stream and past ones, for credits, the recap and history.
    public let sessions: StreamSessionStore
    @ObservationIgnored private let client: TwitchClient
    @ObservationIgnored private let persistence: DeckPersistence
    /// NeonDeck and NeonDeck Dev each keep their own sign-in: they're signed
    /// differently, so sharing one Keychain item makes macOS ask each time
    /// the other app refreshed it, and a refresh by one would spend the
    /// other's single-use refresh token.
    @ObservationIgnored private let tokenItem = KeychainItem(
        service: Bundle.main.bundleIdentifier == "app.neondeck.mac.dev" ? "NeonDeck.Twitch.Dev" : "NeonDeck.Twitch",
        account: "tokens")
    /// What the current sign-in may do.
    @ObservationIgnored private var scopes: Set<String> = []
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var lastSubscribeFailure = ""
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var lastValidated = Date.distantPast

    public init(
        persistence: DeckPersistence = DeckPersistence(), transport: HTTPTransport = URLSessionTransport(),
        sessions: StreamSessionStore = StreamSessionStore()
    ) {
        self.persistence = persistence
        self.sessions = sessions
        let settings = persistence.load(TwitchSettings.self, key: DeckPersistence.Key.twitch) ?? TwitchSettings()
        self.settings = settings
        let tokens = tokenItem.read().flatMap { try? JSONDecoder().decode(TwitchTokens.self, from: $0) }
        client = TwitchClient(clientID: settings.clientID, tokens: tokens, transport: transport)
        client.onTokensChanged = { [tokenItem] tokens in
            tokenItem.write(tokens.flatMap { try? JSONEncoder().encode($0) })
        }
        sessions.onCreditsChanged = { [weak self] credits in self?.deck?.overlayPublisher?.publishCredits(credits) }
    }

    /// Sends the current stream's credits (after a restart, or when the overlay link comes up).
    public func publishCredits() {
        if let credits = sessions.current?.credits { deck?.overlayPublisher?.publishCredits(credits) }
    }

    /// OBS started or stopped streaming.
    public func streamStateChanged(_ active: Bool) {
        if active {
            sessions.obsStreamStarted()
        } else {
            sessions.obsStreamStopped(twitchConnected: user != nil)
        }
    }

    public var user: TwitchUser? {
        if case .signedIn(let user) = auth { return user }
        return nil
    }

    public var isLive: Bool { viewers != nil }

    // MARK: - Sign-in

    /// Picks up a saved sign-in, if any.
    public func start() {
        deck?.twitchPresetNames = settings.presets.map(\.name)
        guard client.isSignedIn, !settings.clientID.isEmpty else { return }
        auth = .connecting
        Task { await finishSignIn() }
    }

    public func signIn() {
        signInTask?.cancel()
        signInTask = Task {
            do {
                auth = .connecting
                let code = try await client.startDeviceFlow()
                auth = .waitingForApproval(code)
                var interval = code.interval
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(interval))
                    do {
                        try await client.pollDeviceToken(code)
                        break
                    } catch TwitchError.authorizationPending {
                        continue
                    } catch TwitchError.slowDown {
                        interval += 5
                    }
                }
                guard !Task.isCancelled else { return }
                await finishSignIn()
            } catch is CancellationError {
                return
            } catch {
                auth = .signedOut
                report(error)
            }
        }
    }

    public func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        if case .waitingForApproval = auth { auth = .signedOut }
    }

    public func signOut() {
        retryTask?.cancel()
        pollTask?.cancel()
        pollTask = nil
        eventSub.disconnect()
        feed = []
        chatters = []
        needsReauth = false
        Task { await client.signOut() }
        auth = .signedOut
        channel = nil
        viewers = nil
        followers = nil
        goals = []
    }

    private func finishSignIn() async {
        retryTask?.cancel()
        do {
            let me = try await client.me()
            auth = .signedIn(me)
            lastValidated = Date()
            scopes = Set(try await client.validate())
            needsReauth = !Set(TwitchScopes.all).isSubset(of: scopes)
            await refreshChannel()
            startPolling()
            startEventSub(me)
        } catch TwitchError.notSignedIn {
            auth = .signedOut
            report(TwitchError.notSignedIn)
        } catch {
            // Twitch unreachable (no network yet, an outage): the saved
            // sign-in is still good, so keep trying rather than sign out.
            guard client.isSignedIn else {
                auth = .signedOut
                report(error)
                return
            }
            auth = .connecting
            report("Can't reach Twitch. Trying again…", isError: true)
            retryTask = Task {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, case .connecting = auth else { return }
                await finishSignIn()
            }
        }
    }

    // MARK: - Polling

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                await refreshStats()
                try? await Task.sleep(for: .seconds(30))
                if Date().timeIntervalSince(lastValidated) > 3600 {
                    lastValidated = Date()
                    do { try await client.validate() } catch { handleSignedOut(error) }
                }
            }
        }
    }

    public func refreshChannel() async {
        guard let user else { return }
        do { channel = try await client.channel(user.id) } catch { report(error) }
    }

    public func refreshStats() async {
        guard let user else { return }
        do {
            let live = try await client.liveStream(user.id)
            viewers = live?.viewers
            let count = try await client.followerCount(user.id)
            sessions.twitchPolled(live: live, followers: count, channel: channel)
            if chatState != .connected, let before = followers, count > before, let deck,
                deck.settings.avatarHappyOnFollow
            {
                deck.setMood(.happy, toggle: false)
            }
            followers = count
            setGoals(try await client.goals(user.id))
            if scopes.contains("moderator:read:chatters"), let list = try? await client.chatters(user.id) {
                chatters = list.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            }
        } catch {
            handleSignedOut(error)
        }
    }

    private func handleSignedOut(_ error: Error) {
        if case TwitchError.notSignedIn = error {
            pollTask?.cancel()
            pollTask = nil
            eventSub.disconnect()
            auth = .signedOut
            report("Twitch sign-in expired. Sign in again in the Twitch tab.", isError: true)
        }
    }

    // MARK: - Channel info

    /// Pushes the edited channel info to Twitch. Returns true on success.
    @discardableResult
    public func apply(_ info: ChannelInfo) async -> Bool {
        guard let user, let current = channel else {
            report(TwitchError.notSignedIn)
            return false
        }
        busy.insert("apply")
        defer { busy.remove("apply") }
        do {
            try await client.updateChannel(user.id, from: current, to: info)
            channel = info
            if settings.syncNowPlaying, info.category?.id != current.category?.id, let name = info.category?.name,
                let deck, deck.overlay.nowPlaying != name
            {
                var overlay = deck.overlay
                overlay.nowPlaying = name
                deck.updateOverlay(overlay)
            }
            report("Twitch updated")
            await refreshChannel()
            return true
        } catch {
            report(error)
            return false
        }
    }

    public func searchCategories(_ text: String) async -> [TwitchCategory] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, user != nil else { return [] }
        return (try? await client.searchCategories(query)) ?? []
    }

    // MARK: - Presets

    public func savePreset(_ preset: TwitchPreset) {
        var s = settings
        if let i = s.presets.firstIndex(where: { $0.id == preset.id }) {
            s.presets[i] = preset
        } else {
            s.presets.append(preset)
        }
        updateSettings(s)
    }

    public func deletePreset(_ preset: TwitchPreset) {
        var s = settings
        s.presets.removeAll { $0.id == preset.id }
        updateSettings(s)
    }

    public func movePreset(from: Int, to: Int) {
        var s = settings
        guard s.presets.indices.contains(from), s.presets.indices.contains(to) else { return }
        s.presets.swapAt(from, to)
        updateSettings(s)
    }

    public func applyPreset(_ preset: TwitchPreset) {
        if presetOffer?.id == preset.id { presetOffer = nil }
        guard let current = channel else {
            report(TwitchError.notSignedIn)
            return
        }
        Task {
            if await apply(preset.applied(to: current)) { report("Preset \"\(preset.name)\" is live") }
        }
    }

    /// Offers the preset tied to a scene, if the channel doesn't match it already.
    public func programSceneChanged(_ scene: String) {
        guard settings.offerPresetOnScene, let channel,
            let preset = settings.presets.first(where: { $0.scene == scene }), !preset.matches(channel)
        else {
            presetOffer = nil
            return
        }
        presetOffer = preset
    }

    public func dismissOffer() { presetOffer = nil }

    // MARK: - Quick actions

    public func marker(description: String = "") {
        run("marker") { user in
            try await self.client.createMarker(user.id, description: description)
            self.sessions.recordMarker()
            self.report("Stream marker added")
        }
    }

    public func clip() {
        run("clip") { user in
            self.lastClipURL = try await self.client.createClip(user.id)
            if let url = self.lastClipURL { self.sessions.recordClip(url) }
            self.report("Clip made. Open it from the Twitch tab.")
        }
    }

    public func runAd(seconds: Int) {
        run("ad") { user in
            let r = try await self.client.startCommercial(user.id, length: seconds)
            self.report("Ad break: \(r.length)s. Next one in \(r.retryAfter / 60) min.")
        }
    }

    public func raid(_ login: String) {
        run("raid") { user in
            let target = try await self.client.user(login: login)
            try await self.client.startRaid(from: user.id, to: target.id)
            self.raidTarget = target.displayName
            self.report("Raid to \(target.displayName) is counting down")
        }
    }

    public func cancelRaid() {
        run("raid") { user in
            try await self.client.cancelRaid(user.id)
            self.raidTarget = nil
            self.report("Raid cancelled")
        }
    }

    public func shoutout(_ login: String) {
        run("shoutout") { user in
            let target = try await self.client.user(login: login)
            try await self.client.shoutout(from: user.id, to: target.id)
            self.report("Shouted out \(target.displayName)")
        }
    }

    public func announce(_ message: String, color: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        run("announce") { user in
            try await self.client.announce(user.id, message: text, color: color)
            self.report("Announcement sent")
        }
    }

    public func runHotkey(_ action: HotkeyAction) {
        switch action {
        case .twitchMarker: marker()
        case .twitchPreset(let i): if settings.presets.indices.contains(i) { applyPreset(settings.presets[i]) }
        default: break
        }
    }

    // MARK: - Chat and alerts

    /// Starts chat and alerts with whatever the sign-in allows, even when
    /// it's missing newer scopes (the banner asks to sign in again).
    private func startEventSub(_ me: TwitchUser) {
        eventSub.onStateChange = { [weak self] state in
            guard let self else { return }
            chatState = state
            deck?.overlayPublisher?.publishChatLive(chatOnOverlay)
        }
        eventSub.onEvent = { [weak self] event in self?.received(event) }
        eventSub.onSession = { [weak self] sessionID in await self?.subscribe(sessionID, userID: me.id) }
        eventSub.disconnect()
        eventSub.connect()
    }

    private func subscribe(_ sessionID: String, userID: String) async {
        var failed: [String] = []
        for sub in EventSubSubscriptions.allowed(for: userID, scopes: scopes) {
            do {
                try await client.subscribe(sub.type, version: sub.version, condition: sub.condition, sessionID: sessionID)
            } catch {
                failed.append(sub.type)
            }
        }
        // Say so once per set of failures, not on every reconnect.
        let key = failed.joined(separator: ", ")
        if !failed.isEmpty, key != lastSubscribeFailure { report("Twitch didn't allow: \(key)", isError: true) }
        lastSubscribeFailure = key
    }

    func received(_ event: EventSubEvent) {
        switch event {
        case .chat(let message):
            append(.message(message))
            publishChat(.message(OverlayChatMessage(message)))
            if message.userID != user?.id { sessions.recordChat(from: message.displayName) }
            if settings.chatSound, message.userID != user?.id, Date().timeIntervalSince(lastSound) > 1 {
                lastSound = Date()
                playSound?(settings.chatSoundName)
            }
        case .alert(let alert):
            append(.alert(alert, test: false))
            sessions.record(alert)
            showAlert(alert)
        case .messageDeleted(let id):
            feed.removeAll { $0.id == id }
            if highlighted?.id == id { clearHighlight() }
            publishChat(.deleted(id: id))
        case .userMessagesCleared(let userID):
            feed.removeAll { if case .message(let m) = $0 { return m.userID == userID } else { return false } }
            if highlighted?.userID == userID { clearHighlight() }
            publishChat(.userCleared(userID: userID))
        case .chatCleared:
            feed.removeAll { if case .message = $0 { return true } else { return false } }
            if highlighted != nil { clearHighlight() }
            publishChat(.cleared)
        case .hypeTrain(let train):
            hypeTrain = train
            deck?.overlayPublisher?.publishHype(train)
        case .goal(let goal, let ended):
            var list = goals
            if let i = list.firstIndex(where: { $0.id == goal.id }) {
                if ended { list.remove(at: i) } else { list[i] = goal }
            } else if !ended {
                list.append(goal)
            }
            setGoals(list)
        }
    }

    private func showAlert(_ alert: TwitchAlert) {
        if settings.alertsOnStream { deck?.overlayPublisher?.publishAlert(alert) }
        if let deck, deck.settings.avatarHappyOnFollow { deck.setMood(.reaction(to: alert), toggle: false) }
    }

    /// Plays a made-up alert on the overlay, to check how it looks.
    public func testAlert(_ kind: TwitchAlert.Kind) {
        let amount: Int = switch kind {
        case .follow, .sub: 0
        case .resub: 6
        case .giftSub: 5
        case .cheer: 500
        case .raid: 42
        }
        let message = kind == .cheer || kind == .resub ? "This is a test alert from NeonDeck" : ""
        let alert = TwitchAlert(kind: kind, user: "NeonDeckTest", amount: amount, tier: "1000", message: message)
        append(.alert(alert, test: true))
        showAlert(alert)
    }

    public func sendChat(_ text: String) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        run("chat") { user in
            try await self.client.sendChat(user.id, sender: user.id, message: message)
        }
    }

    public func clearFeed() { feed = [] }

    private func setGoals(_ new: [TwitchGoal]) {
        guard new != goals else { return }
        goals = new
        deck?.overlayPublisher?.publishGoals(new)
    }

    // MARK: - Moderation and highlights

    /// Shows a chat message big on stream for a while.
    public func highlight(_ message: ChatMessage) {
        highlighted = message
        deck?.overlayPublisher?.publishHighlight(OverlayHighlight(message))
        highlightTask?.cancel()
        highlightTask = Task {
            try? await Task.sleep(for: .seconds(Self.highlightSeconds))
            guard !Task.isCancelled else { return }
            clearHighlight()
        }
    }

    public func clearHighlight() {
        highlightTask?.cancel()
        highlighted = nil
        deck?.overlayPublisher?.publishHighlight(OverlayHighlight(nil))
    }

    public func deleteMessage(_ message: ChatMessage) {
        run("mod") { user in
            try await self.client.deleteChatMessage(user.id, messageID: message.id)
            self.report("Message deleted")
        }
    }

    /// Times out the sender; nil seconds bans them.
    public func timeout(_ message: ChatMessage, seconds: Int?) {
        run("mod") { user in
            try await self.client.ban(user.id, userID: message.userID, seconds: seconds)
            if let seconds {
                self.report("\(message.displayName) timed out for \(DeckFormat.duration(TimeInterval(seconds)))")
            } else {
                self.report("\(message.displayName) banned")
            }
        }
    }

    /// NeonDeck is receiving chat, so the overlays take it from here rather
    /// than their own anonymous connection to Twitch.
    public var chatOnOverlay: Bool { chatState == .connected && scopes.contains("user:read:chat") }

    private func publishChat(_ event: OverlayChatEvent) {
        deck?.overlayPublisher?.publishChat(event)
    }

    /// Categories that aren't games, so no game capture is expected.
    static let nonGameCategories: Set<String> = [
        "Just Chatting", "Software and Game Development", "Science & Technology", "Art", "Music",
        "Talk Shows & Podcasts", "Makers & Crafting", "IRL", "Special Events", "Co-working & Studying", "ASMR",
        "Fitness & Health", "Food & Drink", "Travel & Outdoors", "Politics", "Sports", "Writing & Reading",
    ]

    /// Whether the channel's category is a game; nil when it isn't known.
    public var isGamingCategory: Bool? {
        guard let name = channel?.category?.name, !name.isEmpty else { return nil }
        return !Self.nonGameCategories.contains(name)
    }

    /// Sends the current goals, hype train and highlight again (when the overlay link comes up).
    public func publishWidgets() {
        deck?.overlayPublisher?.publishChatLive(chatOnOverlay)
        deck?.overlayPublisher?.publishGoals(goals)
        deck?.overlayPublisher?.publishHype(hypeTrain)
    }

    private func append(_ item: ChatFeedItem) {
        feed.append(item)
        if feed.count > Self.feedLimit { feed.removeFirst(feed.count - Self.feedLimit) }
    }

    // MARK: - Settings

    public func updateSettings(_ new: TwitchSettings) {
        let old = settings
        settings = new
        persistence.save(new, key: DeckPersistence.Key.twitch)
        deck?.twitchPresetNames = new.presets.map(\.name)
        if old.clientID != new.clientID {
            client.clientID = new.clientID
            if client.isSignedIn { signOut() }
        }
    }

    // MARK: - Helpers

    private func run(_ key: String, _ action: @escaping @MainActor (TwitchUser) async throws -> Void) {
        guard let user else {
            report(TwitchError.notSignedIn)
            return
        }
        busy.insert(key)
        Task {
            defer { busy.remove(key) }
            do { try await action(user) } catch {
                handleSignedOut(error)
                report(error)
            }
        }
    }

    private func report(_ error: Error) { report(error.localizedDescription, isError: true) }

    private func report(_ text: String, isError: Bool = false) { deck?.show(text, isError: isError) }
}

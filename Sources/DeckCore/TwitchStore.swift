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

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TwitchSettings()
        clientID = try c.decodeIfPresent(String.self, forKey: .clientID) ?? d.clientID
        presets = try c.decodeIfPresent([TwitchPreset].self, forKey: .presets) ?? d.presets
        offerPresetOnScene = try c.decodeIfPresent(Bool.self, forKey: .offerPresetOnScene) ?? d.offerPresetOnScene
        syncNowPlaying = try c.decodeIfPresent(Bool.self, forKey: .syncNowPlaying) ?? d.syncNowPlaying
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

    @ObservationIgnored public weak var deck: DeckStore?
    @ObservationIgnored private let client: TwitchClient
    @ObservationIgnored private let persistence: DeckPersistence
    @ObservationIgnored private let tokenItem = KeychainItem(service: "NeonDeck.Twitch", account: "tokens")
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var lastValidated = Date.distantPast

    public init(persistence: DeckPersistence = DeckPersistence(), transport: HTTPTransport = URLSessionTransport()) {
        self.persistence = persistence
        let settings = persistence.load(TwitchSettings.self, key: DeckPersistence.Key.twitch) ?? TwitchSettings()
        self.settings = settings
        let tokens = tokenItem.read().flatMap { try? JSONDecoder().decode(TwitchTokens.self, from: $0) }
        client = TwitchClient(clientID: settings.clientID, tokens: tokens, transport: transport)
        client.onTokensChanged = { [tokenItem] tokens in
            tokenItem.write(tokens.flatMap { try? JSONEncoder().encode($0) })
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
        pollTask?.cancel()
        pollTask = nil
        Task { await client.signOut() }
        auth = .signedOut
        channel = nil
        viewers = nil
        followers = nil
        goals = []
    }

    private func finishSignIn() async {
        do {
            let me = try await client.me()
            auth = .signedIn(me)
            lastValidated = Date()
            await refreshChannel()
            startPolling()
        } catch {
            auth = .signedOut
            report(error)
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
            viewers = try await client.viewerCount(user.id)
            let count = try await client.followerCount(user.id)
            if let before = followers, count > before, let deck, deck.settings.avatarHappyOnFollow {
                deck.setMood(.happy, toggle: false)
            }
            followers = count
            goals = try await client.goals(user.id)
        } catch {
            handleSignedOut(error)
        }
    }

    private func handleSignedOut(_ error: Error) {
        if case TwitchError.notSignedIn = error {
            pollTask?.cancel()
            pollTask = nil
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
            self.report("Stream marker added")
        }
    }

    public func clip() {
        run("clip") { user in
            self.lastClipURL = try await self.client.createClip(user.id)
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

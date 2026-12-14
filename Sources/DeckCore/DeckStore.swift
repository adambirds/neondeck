import Foundation
import OBSKit
import TwitchKit
import Observation

/// Finds app windows. Only the Mac has one; an iPad deck relays window
/// switches to the Mac through OBS instead.
@MainActor
public protocol WindowProviding: AnyObject {
    /// Each app's normal windows: visible ones first, front to back, then
    /// minimised ones and those on other Spaces.
    func windows(bundleIDs: [String]) -> [String: [AppWindow]]
}

/// Pushes overlay text to the overlay pages (the Mac's local server).
@MainActor
public protocol OverlayPublishing: AnyObject {
    func publish(_ state: OverlayState)
    func publishAvatar(_ state: AvatarState)
    /// Shows a follow, sub, cheer or raid on the alerts overlay.
    func publishAlert(_ alert: TwitchAlert)
    /// The Ending scene's rolling credits for this stream.
    func publishCredits(_ credits: StreamCredits)
    /// Creator goals for the goal bars.
    func publishGoals(_ goals: [TwitchGoal])
    func publishHype(_ hype: HypeTrain)
    /// A chat message to show big on stream (or none).
    func publishHighlight(_ highlight: OverlayHighlight)
    /// A chat message, deletion or clear for the overlays' chat.
    func publishChat(_ event: OverlayChatEvent)
    /// Whether NeonDeck is supplying the overlays' chat right now.
    func publishChatLive(_ live: Bool)
    /// When the BRB scene went live (nil when it isn't), for its timer.
    func publishAway(since: Date?)
}

extension OverlayPublishing {
    public func publishAlert(_ alert: TwitchAlert) {}
    public func publishCredits(_ credits: StreamCredits) {}
    public func publishGoals(_ goals: [TwitchGoal]) {}
    public func publishHype(_ hype: HypeTrain) {}
    public func publishHighlight(_ highlight: OverlayHighlight) {}
    public func publishChat(_ event: OverlayChatEvent) {}
    public func publishChatLive(_ live: Bool) {}
    public func publishAway(since: Date?) {}
}

public enum DeckError: Error, LocalizedError, Equatable {
    case noWindow(app: String)
    case noStreamWindow(app: String)
    case missingSource(String)
    case unknownApp

    public var errorDescription: String? {
        switch self {
        case .noWindow(let app): return "\(app) has no open window on screen"
        case .noStreamWindow(let app): return "\(app) has no window on the stream screen"
        case .missingSource(let s): return "OBS has no \"\(s)\" in the Coding scene"
        case .unknownApp: return "That app isn't on the deck"
        }
    }
}

struct SceneItem: Sendable, Equatable {
    var id: Int
    var source: String
    var enabled: Bool
    var index: Int
}

/// The deck's state and every action it can take. Shared by all platforms.
@MainActor
@Observable
public final class DeckStore {
    public private(set) var connection: OBSConnectionState = .disconnected
    /// Deck scenes (those matching the prefix), bottom of OBS's list first.
    public private(set) var scenes: [String] = []
    /// Every OBS scene, deck or not.
    @ObservationIgnored private var scenesAll: [String] = []
    public private(set) var programScene: String?
    public private(set) var micMuted = false
    public private(set) var gameAudioMuted = false
    public private(set) var micLevel = 0.0
    public private(set) var gameLevel = 0.0
    public private(set) var webcamOn = false
    /// Camera, avatar or neither in the webcam's spot.
    public private(set) var cameraMode = CameraMode.camera
    public private(set) var avatarMood: AvatarMood?
    /// What the avatar overlay is showing.
    public private(set) var avatar = AvatarState()
    /// Whether the webcam has the background removal filter at all.
    public private(set) var backgroundRemovalAvailable = false
    public private(set) var backgroundRemovalOn = false
    public private(set) var stream = OutputStatus()
    public private(set) var health = StreamHealth()
    /// OBS has the replay buffer turned on in its output settings.
    public private(set) var replayAvailable = false
    public private(set) var replayBufferActive = false
    /// A replay is on screen.
    public private(set) var replayPlaying = false
    @ObservationIgnored private var sceneBeforeReplay: String?
    /// When NeonDeck asked OBS to save a replay. Only a save it asked for
    /// (not OBS's own Save Replay hotkey) plays, and only soon after.
    @ObservationIgnored private var replayRequestedAt: Date?
    /// The stream state last passed to `onStreamStateChanged`.
    @ObservationIgnored private var reportedStreamActive: Bool?
    @ObservationIgnored private var lastBytes: (bytes: Int, at: Date)?
    @ObservationIgnored private var lastFrames: (render: Int, renderSkipped: Int, output: Int, outputSkipped: Int)?
    @ObservationIgnored private var statsTick = 0
    public private(set) var record = OutputStatus()
    /// Problems that last: a struggling network, a muted mic, no game picture.
    public private(set) var warnings: [DeckWarning] = []
    /// The Go Live check, while it has something to show.
    public var preflight: PreflightReport?
    public private(set) var preflightRunning = false
    /// When the BRB scene went live, for the overlay's "Away for" timer.
    public private(set) var awaySince: Date?
    @ObservationIgnored private var networkWatch = NetworkWatch()
    @ObservationIgnored private var captureWatch = CaptureWatch()
    @ObservationIgnored private var mutedMicWatch = MutedMicWatch()
    public private(set) var currentView: ViewTarget?
    public private(set) var busyView: ViewTarget?
    public private(set) var notice: DeckNotice?
    public private(set) var settings: DeckSettings
    public private(set) var overlay: OverlayState
    public private(set) var hotkeys: [HotkeyBinding]
    public private(set) var connectionSettings: ConnectionSettings
    /// Each deck app's open windows, kept current on the Mac.
    public private(set) var appWindows: [String: [AppWindow]] = [:]
    /// Windows the user pinned, by app bundle ID. Window IDs don't survive
    /// an app restart, so pins aren't saved.
    public private(set) var pinnedWindows: [String: Int] = [:]
    /// The display OBS's full-desktop capture shows.
    public private(set) var desktopDisplayUUID: String?

    /// Set on the Mac. Without it, window switches are relayed through OBS.
    @ObservationIgnored public weak var windows: WindowProviding?
    @ObservationIgnored public weak var overlayPublisher: OverlayPublishing? {
        didSet {
            overlayPublisher?.publish(overlay.cleaned)
            overlayPublisher?.publishAvatar(avatar)
            overlayPublisher?.publishAway(since: awaySince)
        }
    }
    /// Turns connection settings into an endpoint. The Mac replaces this to
    /// read OBS's own WebSocket config.
    @ObservationIgnored public var endpointResolver: (ConnectionSettings) -> OBSEndpoint = { settings in
        OBSEndpoint(host: settings.host, port: settings.port, password: PasswordStore.read() ?? "")
    }
    /// Called when a warning appears (for a notification).
    @ObservationIgnored public var onWarning: ((DeckWarning) -> Void)?
    /// Whether this stream is a gaming one (from the Twitch category); nil
    /// when unknown. The Go Live check only wants a game picture for those.
    @ObservationIgnored public var isGamingStream: (() -> Bool?)?
    /// More Go Live checks from outside the deck (Twitch).
    @ObservationIgnored public var extraPreflight: (() -> [PreflightItem])?
    /// Called when OBS starts (true) or stops (false) streaming.
    @ObservationIgnored public var onStreamStateChanged: ((Bool) -> Void)?
    @ObservationIgnored public var onHotkeysChanged: (([HotkeyBinding]) -> Void)?
    /// Called when the live scene changes (Twitch presets can follow scenes).
    @ObservationIgnored public var onProgramSceneChanged: ((String) -> Void)?
    /// Runs Twitch hotkeys; set by whoever owns the Twitch store.
    @ObservationIgnored public var onTwitchHotkey: ((HotkeyAction) -> Void)?
    /// Twitch preset names, for hotkey labels and default bindings.
    public var twitchPresetNames: [String] = [] {
        didSet { if oldValue.count != twitchPresetNames.count { mergeHotkeys() } }
    }

    @ObservationIgnored private let obs: OBSClient
    @ObservationIgnored private let persistence: DeckPersistence
    @ObservationIgnored private let senderID = UUID().uuidString
    @ObservationIgnored private var items: [String: [SceneItem]] = [:]
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var trackTask: Task<Void, Never>?
    /// The window each app's capture input points at, as far as we know.
    @ObservationIgnored private var captureWindows: [String: Int] = [:]
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var wantsConnection = false
    @ObservationIgnored private var voice = VoiceDetector()
    @ObservationIgnored private var rawMicLevel = 0.0
    @ObservationIgnored private var moodTask: Task<Void, Never>?

    public init(persistence: DeckPersistence = DeckPersistence(), obs: OBSClient = OBSClient()) {
        self.persistence = persistence
        self.obs = obs
        let settings = persistence.load(DeckSettings.self, key: DeckPersistence.Key.settings) ?? DeckSettings()
        self.settings = settings
        self.overlay = persistence.load(OverlayState.self, key: DeckPersistence.Key.overlay) ?? OverlayState()
        self.connectionSettings =
            persistence.load(ConnectionSettings.self, key: DeckPersistence.Key.connection) ?? ConnectionSettings()
        self.hotkeys =
            persistence.load([HotkeyBinding].self, key: DeckPersistence.Key.hotkeys)
            ?? HotkeyBinding.defaults(sceneCount: 6, appCount: settings.apps.count)
        voice = VoiceDetector(talkDB: settings.avatarTalkDB, shoutDB: settings.avatarShoutDB)
        avatar.style = settings.avatarStyle
        obs.onStateChange = { [weak self] state in self?.connectionChanged(state) }
        obs.onEvent = { [weak self] event in self?.handle(event) }
    }

    public var canSwitchWindows: Bool { windows != nil }

    // MARK: - Connection

    public func start() {
        wantsConnection = true
        connect()
        startTracking()
    }

    public func reconnect() {
        retryTask?.cancel()
        retryTask = nil
        connect()
    }

    private func connect() {
        obs.connect(to: endpointResolver(connectionSettings))
    }

    private func connectionChanged(_ state: OBSConnectionState) {
        connection = state
        switch state {
        case .connected:
            retryTask?.cancel()
            retryTask = nil
            Task { await refreshAll() }
            startPolling()
        case .failed, .disconnected:
            pollTask?.cancel()
            pollTask = nil
            stream.active = false
            record.active = false
            warnings = []
            scheduleRetry()
        case .connecting:
            break
        }
    }

    private func scheduleRetry() {
        guard wantsConnection, retryTask == nil else { return }
        retryTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            retryTask = nil
            if connection != .connected && connection != .connecting { connect() }
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                await pollOutputs()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: - Loading state

    private func refreshAll() async {
        do {
            let list = try await obs.request("GetSceneList")
            applySceneList(list["scenes"] ?? [])
            programScene = list["currentProgramSceneName"]?.string
            updateAway()
            await refreshMutes()
            await refreshBackgroundFilter()
            await refreshDesktopDisplay()
            try await loadAllItems()
            mergeHotkeys()
            await pollOutputs()
        } catch {
            show(error)
        }
    }

    private func refreshMutes() async {
        if let r = try? await obs.request("GetInputMute", ["inputName": .string(settings.micInput)]) {
            micMuted = r["inputMuted"]?.bool ?? false
        }
        if let r = try? await obs.request("GetInputMute", ["inputName": .string(settings.gameAudioInput)]) {
            gameAudioMuted = r["inputMuted"]?.bool ?? false
        }
    }

    private func refreshBackgroundFilter() async {
        let r = try? await obs.request(
            "GetSourceFilter",
            ["sourceName": .string(settings.webcamSource), "filterName": .string(settings.backgroundFilter)])
        backgroundRemovalAvailable = r != nil
        backgroundRemovalOn = r?["filterEnabled"]?.bool ?? false
    }

    private func refreshDesktopDisplay() async {
        let r = try? await obs.request("GetInputSettings", ["inputName": .string(settings.desktopSource)])
        desktopDisplayUUID = r?["inputSettings"]?["display_uuid"]?.string
    }

    private func applySceneList(_ list: JSON) {
        let all = (list.array ?? []).compactMap { scene -> (String, Int)? in
            guard let name = scene["sceneName"]?.string else { return nil }
            return (name, scene["sceneIndex"]?.int ?? 0)
        }
        // obs-websocket numbers scenes from the bottom of OBS's list up, which
        // for the CAGWA scenes is stream order: Starting Soon first.
        scenesAll = all.map(\.0)
        scenes = all.sorted { $0.1 < $1.1 }.map(\.0).filter { $0.hasPrefix(settings.scenePrefix) }
    }

    private func loadAllItems() async throws {
        items = [:]
        for scene in scenes { try await loadItems(scene) }
        recomputeDerived()
    }

    private func loadItems(_ scene: String) async throws {
        let r = try await obs.request("GetSceneItemList", ["sceneName": .string(scene)])
        items[scene] = (r["sceneItems"]?.array ?? []).compactMap { item in
            guard let id = item["sceneItemId"]?.int, let source = item["sourceName"]?.string else { return nil }
            return SceneItem(
                id: id, source: source, enabled: item["sceneItemEnabled"]?.bool ?? false,
                index: item["sceneItemIndex"]?.int ?? 0)
        }
    }

    private func recomputeDerived() {
        webcamOn = items.values.joined().contains { $0.source == settings.webcamSource && $0.enabled }
        let avatarOn = items.values.joined().contains { $0.source == settings.avatarSource && $0.enabled }
        cameraMode = webcamOn ? .camera : (avatarOn ? .avatar : .off)
        let shown = (items[settings.codingScene] ?? [])
            .filter { $0.enabled && settings.captureSources.contains($0.source) }
            .max { $0.index < $1.index }
        currentView = shown.flatMap { settings.target(forSource: $0.source) }
    }

    private func pollOutputs() async {
        guard connection == .connected else { return }
        if let s = try? await obs.request("GetStreamStatus") {
            stream = OutputStatus(
                active: s["outputActive"]?.bool ?? false,
                timecode: DeckFormat.timecode(s["outputTimecode"]?.string ?? "00:00:00"),
                skippedFrames: s["outputSkippedFrames"]?.int ?? 0,
                totalFrames: s["outputTotalFrames"]?.int ?? 0,
                congestion: s["outputCongestion"]?.double ?? 0,
                bytes: s["outputBytes"]?.int ?? 0)
            updateBitrate(Date())
        }
        statsTick += 1
        if statsTick % 2 == 0 { await pollStats() }
        if statsTick % 5 == 1 {
            if let r = try? await obs.request("GetReplayBufferStatus") {
                replayAvailable = true
                replayBufferActive = r["outputActive"]?.bool ?? false
            } else {
                replayAvailable = false
                replayBufferActive = false
            }
        }
        // Catches a start or stop whose event arrived late, was missed while
        // disconnected, or happened before NeonDeck opened.
        streamStateChanged(stream.active)
        if statsTick % 2 == 1 { await watchCapture() }
        updateWarnings()
        if let r = try? await obs.request("GetRecordStatus") {
            record = OutputStatus(
                active: r["outputActive"]?.bool ?? false,
                timecode: DeckFormat.timecode(r["outputTimecode"]?.string ?? "00:00:00"))
        }
    }

    private func updateBitrate(_ now: Date) {
        defer { lastBytes = stream.active ? (stream.bytes, now) : nil }
        guard stream.active else {
            health.bitrateKbps = 0
            return
        }
        guard let last = lastBytes, stream.bytes >= last.bytes else { return }
        let seconds = now.timeIntervalSince(last.at)
        guard seconds > 0.2 else { return }
        health.bitrateKbps = Double(stream.bytes - last.bytes) * 8 / 1000 / seconds
        health.bitrateHistory.append(health.bitrateKbps)
        if health.bitrateHistory.count > StreamHealth.historyLength { health.bitrateHistory.removeFirst() }
    }

    private func pollStats() async {
        guard let s = try? await obs.request("GetStats") else { return }
        health.cpuPercent = s["cpuUsage"]?.double ?? 0
        health.memoryMB = s["memoryUsage"]?.double ?? 0
        health.fps = s["activeFps"]?.double ?? 0
        health.renderMs = s["averageFrameRenderTime"]?.double ?? 0
        health.diskGB = (s["availableDiskSpace"]?.double ?? 0) / 1024
        let now = (
            render: s["renderTotalFrames"]?.int ?? 0, renderSkipped: s["renderSkippedFrames"]?.int ?? 0,
            output: s["outputTotalFrames"]?.int ?? 0, outputSkipped: s["outputSkippedFrames"]?.int ?? 0
        )
        if let last = lastFrames {
            func pct(_ skipped: Int, _ total: Int) -> Double { total > 0 ? Double(max(skipped, 0)) / Double(total) * 100 : 0 }
            health.renderLagPercent = pct(now.renderSkipped - last.renderSkipped, now.render - last.render)
            health.encoderLagPercent = pct(now.outputSkipped - last.outputSkipped, now.output - last.output)
        }
        lastFrames = now
    }

    /// OBS's stream started or stopped (from its event, or noticed by a poll).
    private func streamStateChanged(_ active: Bool) {
        if reportedStreamActive == nil, !active {
            reportedStreamActive = false  // just connected, not streaming
            return
        }
        guard active != reportedStreamActive else { return }
        reportedStreamActive = active
        onStreamStateChanged?(active)
        guard settings.replayWithStream, replayAvailable else { return }
        if active, !replayBufferActive {
            replayBufferActive = true
            run { try await self.obs.request("StartReplayBuffer") }
        } else if !active, replayBufferActive {
            replayBufferActive = false
            run { try await self.obs.request("StopReplayBuffer") }
        }
    }

    // MARK: - Warnings and the capture watchdog

    /// The game capture's item in the live scene, if it's showing there.
    private var liveCaptureItem: (scene: String, id: Int)? {
        guard let scene = programScene,
            let item = items[scene]?.first(where: { $0.source == settings.gameCaptureInput && $0.enabled })
        else { return nil }
        return (scene, item.id)
    }

    /// Whether the game capture has a picture. OBS reports a 0×0 source
    /// when the capture card stops sending frames. Nil when it can't tell.
    private func captureHasPicture(scene: String, id: Int) async -> Bool? {
        guard
            let r = try? await obs.request(
                "GetSceneItemTransform", ["sceneName": .string(scene), "sceneItemId": .int(id)])
        else { return nil }
        return (r["sceneItemTransform"]?["sourceWidth"]?.double ?? 0) > 0
    }

    /// Restarts the game capture if it loses its picture while on screen.
    private func watchCapture() async {
        guard settings.captureWatchdog else { return }
        var picture: Bool?
        if let item = liveCaptureItem { picture = await captureHasPicture(scene: item.scene, id: item.id) }
        let name = settings.gameCaptureInput
        switch captureWatch.check(hasPicture: picture, at: Date()) {
        case .none:
            break
        case .restart:
            show("\(name) has no picture. Restarting it…")
            await restartCapture()
        case .giveUp:
            setWarning(
                DeckWarning(
                    .capture, title: "\(name) has no picture",
                    detail: "Restarting it didn't help. Check the console is on and the capture card's cables."),
                kind: .capture)
        case .recovered:
            setWarning(nil, kind: .capture)
            show("\(name) picture is back")
        case .stopped:
            setWarning(nil, kind: .capture)
        }
    }

    /// Restarts the game capture now (from the Go Live check).
    public func restartGameCapture() {
        Task {
            await restartCapture()
            show("Restarted \(settings.gameCaptureInput)")
        }
    }

    /// Re-selects the capture device, which makes OBS open it again.
    private func restartCapture() async {
        let name = settings.gameCaptureInput
        guard let r = try? await obs.request("GetInputSettings", ["inputName": .string(name)]),
            let device = r["inputSettings"]?["device"]?.string, !device.isEmpty
        else {
            show("Couldn't read \(name)'s device from OBS", isError: true)
            return
        }
        _ = try? await obs.request(
            "SetInputSettings", ["inputName": .string(name), "inputSettings": ["device": ""], "overlay": true])
        try? await Task.sleep(for: .seconds(1))
        // Always try to put the device back, even if clearing it failed.
        do {
            try await obs.request(
                "SetInputSettings",
                ["inputName": .string(name), "inputSettings": ["device": .string(device)], "overlay": true])
        } catch {
            show(error)
        }
    }

    private func updateWarnings(now: Date = Date()) {
        networkWatch.add(stream, at: now)
        setWarning(settings.warnNetwork ? networkWatch.warning(bitrateKbps: health.bitrateKbps) : nil, kind: .network)
        let quiet = programScene.map { settings.quietScenes.contains($0) } ?? true
        let muted = mutedMicWatch.update(live: stream.active, muted: micMuted, quietScene: quiet, at: now)
        let scene = programScene.map { settings.displayName(forScene: $0) } ?? "stream"
        setWarning(
            settings.warnMutedMic && muted
                ? DeckWarning(.micMuted, title: "Your mic is muted", detail: "You're live on \(scene) and nobody can hear you.")
                : nil,
            kind: .micMuted)
    }

    private func setWarning(_ warning: DeckWarning?, kind: DeckWarning.Kind) {
        let old = warnings.first { $0.kind == kind }
        guard old != warning else { return }
        warnings.removeAll { $0.kind == kind }
        guard let warning else { return }
        warnings.append(warning)
        if old == nil { onWarning?(warning) }
    }

    // MARK: - Go live

    /// Checks everything is ready, then switches to Starting Soon and goes
    /// live. If something needs a look, `preflight` lists it instead.
    public func goLive() {
        guard !preflightRunning else { return }
        preflightRunning = true
        Task {
            defer { preflightRunning = false }
            let report = PreflightReport(items: await preflightChecks())
            if report.problems.isEmpty {
                startStream()
            } else {
                preflight = report
            }
        }
    }

    /// Goes live despite the problems the check found.
    public func goLiveAnyway() {
        preflight = nil
        startStream()
    }

    func preflightChecks() async -> [PreflightItem] {
        var list = [
            PreflightItem(id: "mic", title: "Mic on", ok: !micMuted, detail: micMuted ? "Your mic is muted in OBS." : "")
        ]
        if isGamingStream?() == true {
            let name = settings.gameCaptureInput
            var picture: Bool?
            var found = false
            for (scene, sceneItems) in items {
                guard let item = sceneItems.first(where: { $0.source == name }) else { continue }
                found = true
                picture = await captureHasPicture(scene: scene, id: item.id)
                break
            }
            let detail =
                !found
                ? "OBS has no \"\(name)\" in the deck scenes."
                : picture == true ? "" : "\(name) has no picture. Is the console on?"
            list.append(PreflightItem(id: "capture", title: "Game picture", ok: picture == true, detail: detail))
        }
        if settings.replayWithStream {
            list.append(
                PreflightItem(
                    id: "replay", title: "Replay buffer", ok: replayAvailable,
                    detail: replayAvailable ? "" : "Turn it on in OBS: Settings → Output → Replay Buffer."))
        }
        return list + (extraPreflight?() ?? [])
    }

    private func startStream() {
        let starting = settings.startingScene
        run {
            if self.scenesAll.contains(starting), self.programScene != starting {
                try await self.obs.request("SetCurrentProgramScene", ["sceneName": .string(starting)])
            }
            try await self.obs.request("StartStream")
        }
    }

    // MARK: - Overlays

    /// Reloads every browser source in OBS (the overlays pick up changes to
    /// their files). Chat and the BRB timer carry on from NeonDeck.
    public func reloadOverlays() {
        run {
            let list = try await self.obs.request("GetInputList", ["inputKind": "browser_source"])
            let names = (list["inputs"]?.array ?? []).compactMap { $0["inputName"]?.string }
            for name in names {
                try await self.obs.request(
                    "PressInputPropertiesButton", ["inputName": .string(name), "propertyName": "refreshnocache"])
            }
            self.show("Reloaded \(names.count) overlays")
        }
    }

    /// Starts the BRB timer when BRB goes live and stops it when it ends.
    private func updateAway() {
        let onBRB = programScene == settings.brbScene
        guard onBRB != (awaySince != nil) else { return }
        awaySince = onBRB ? Date() : nil
        overlayPublisher?.publishAway(since: awaySince)
    }

    // MARK: - Instant replay

    /// Saves the replay buffer; OBS then reports the file and the replay plays.
    public func instantReplay() {
        if replayPlaying {
            endReplay()
            return
        }
        guard replayAvailable else {
            show("Turn on the replay buffer in OBS: Settings → Output → Replay Buffer", isError: true)
            return
        }
        run {
            if !self.replayBufferActive {
                try await self.obs.request("StartReplayBuffer")
                self.replayBufferActive = true
                self.show("Replay buffer started. Replays work in a few seconds.")
                return
            }
            self.replayRequestedAt = Date()
            do {
                try await self.obs.request("SaveReplayBuffer")
            } catch {
                self.replayRequestedAt = nil
                throw error
            }
            self.show("Saving replay…")
        }
    }

    private func playReplay(_ path: String) {
        guard scenesAll.contains(settings.replayScene) else {
            show("No \"\(settings.replayScene)\" scene in OBS to play replays in", isError: true)
            return
        }
        run {
            try await self.obs.request(
                "SetInputSettings",
                [
                    "inputName": .string(self.settings.replaySource),
                    "inputSettings": ["local_file": .string(path), "is_local_file": true, "restart_on_activate": true],
                ])
            if self.programScene != self.settings.replayScene { self.sceneBeforeReplay = self.programScene }
            try await self.obs.request("SetCurrentProgramScene", ["sceneName": .string(self.settings.replayScene)])
            try? await self.obs.request(
                "TriggerMediaInputAction",
                [
                    "inputName": .string(self.settings.replaySource),
                    "mediaAction": "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART",
                ])
            self.replayPlaying = true
        }
    }

    /// Goes back to the scene that was live before the replay.
    public func endReplay() {
        replayPlaying = false
        guard programScene == settings.replayScene, let back = sceneBeforeReplay else { return }
        sceneBeforeReplay = nil
        run { try await self.obs.request("SetCurrentProgramScene", ["sceneName": .string(back)]) }
    }

    // MARK: - Events

    private func handle(_ event: OBSEvent) {
        let d = event.data
        switch event.type {
        case "CurrentProgramSceneChanged":
            programScene = d["sceneName"]?.string
            updateAway()
            if programScene != settings.replayScene { replayRequestedAt = nil }
            // Switched away from the replay by hand: it's over.
            if replayPlaying, programScene != settings.replayScene {
                replayPlaying = false
                sceneBeforeReplay = nil
            }
            if let scene = programScene { onProgramSceneChanged?(scene) }
            updateAvatar()
        case "SceneListChanged":
            applySceneList(d["scenes"] ?? [])
            Task { try? await loadAllItems(); mergeHotkeys() }
        case "SceneNameChanged", "InputNameChanged":
            Task { await refreshAll() }
        case "InputSettingsChanged":
            if d["inputName"]?.string == settings.desktopSource {
                Task { await refreshDesktopDisplay() }
            } else if let name = d["inputName"]?.string,
                let app = settings.apps.first(where: { $0.inputName == name })
            {
                // Someone changed the capture in OBS: check it on the next tick.
                captureWindows[app.bundleID] = nil
            }
        case "InputMuteStateChanged":
            let muted = d["inputMuted"]?.bool ?? false
            if d["inputName"]?.string == settings.micInput {
                micMuted = muted
                updateAvatar()
            }
            if d["inputName"]?.string == settings.gameAudioInput { gameAudioMuted = muted }
        case "InputVolumeMeters":
            let levels = DeckFormat.meterLevels(d["inputs"] ?? [])
            let mic = levels[settings.micInput] ?? 0
            let game = levels[settings.gameAudioInput] ?? 0
            if abs(mic - micLevel) > 0.01 { micLevel = mic }
            if abs(game - gameLevel) > 0.01 { gameLevel = game }
            rawMicLevel = DeckFormat.meterMagnitudes(d["inputs"] ?? [])[settings.micInput] ?? 0
            updateAvatar()
        case "StreamStateChanged":
            stream.active = d["outputActive"]?.bool ?? false
            switch d["outputState"]?.string {
            case "OBS_WEBSOCKET_OUTPUT_STARTED": streamStateChanged(true)
            case "OBS_WEBSOCKET_OUTPUT_STOPPED": streamStateChanged(false)
            default: break
            }
        case "ReplayBufferStateChanged":
            replayAvailable = true
            replayBufferActive = d["outputActive"]?.bool ?? false
        case "ReplayBufferSaved":
            // Play only the save NeonDeck asked for, and only if nothing
            // (Panic, a scene switch) has happened since.
            guard let asked = replayRequestedAt, Date().timeIntervalSince(asked) < 15,
                let path = d["savedReplayPath"]?.string
            else { return }
            replayRequestedAt = nil
            playReplay(path)
        case "MediaInputPlaybackEnded":
            if d["inputName"]?.string == settings.replaySource, replayPlaying { endReplay() }
        case "RecordStateChanged":
            record.active = d["outputActive"]?.bool ?? false
        case "SceneItemEnableStateChanged":
            guard let scene = d["sceneName"]?.string, let id = d["sceneItemId"]?.int,
                let i = items[scene]?.firstIndex(where: { $0.id == id })
            else { return }
            items[scene]?[i].enabled = d["sceneItemEnabled"]?.bool ?? false
            recomputeDerived()
        case "SceneItemCreated", "SceneItemRemoved", "SceneItemListReindexed":
            guard let scene = d["sceneName"]?.string, scenes.contains(scene) else { return }
            Task {
                try? await loadItems(scene)
                recomputeDerived()
            }
        case "SourceFilterEnableStateChanged":
            if d["sourceName"]?.string == settings.webcamSource, d["filterName"]?.string == settings.backgroundFilter {
                backgroundRemovalOn = d["filterEnabled"]?.bool ?? false
            }
        case "SourceFilterCreated", "SourceFilterRemoved", "SourceFilterNameChanged":
            if d["sourceName"]?.string == settings.webcamSource {
                Task { await refreshBackgroundFilter() }
            }
        case "CustomEvent":
            handleRelay(d)
        case "ExitStarted":
            connection = .failed("OBS is closing")
        default:
            break
        }
    }

    private func handleRelay(_ data: JSON) {
        guard let envelope = DeckEnvelope.decode(data), envelope.sender != senderID else { return }
        switch envelope.command {
        case .switchView(let target, let switchScene):
            guard windows != nil else { return }
            Task { await performSwitch(target, switchScene: switchScene, explicit: true) }
        case .setOverlay(let state):
            guard overlayPublisher != nil else { return }
            applyOverlay(state, relay: false)
        }
    }

    private func relay(_ command: DeckCommand) async {
        do {
            let data = try JSON(encoding: DeckEnvelope(sender: senderID, command: command))
            try await obs.request("BroadcastCustomEvent", ["eventData": data])
        } catch {
            show(error)
        }
    }

    // MARK: - Actions

    public func selectScene(_ scene: String) {
        replayRequestedAt = nil
        run { try await self.obs.request("SetCurrentProgramScene", ["sceneName": .string(scene)]) }
    }

    public func toggleMic() {
        let muted = !micMuted
        run {
            try await self.obs.request(
                "SetInputMute", ["inputName": .string(self.settings.micInput), "inputMuted": .bool(muted)])
        }
    }

    public func toggleGameAudio() {
        let muted = !gameAudioMuted
        run {
            try await self.obs.request(
                "SetInputMute", ["inputName": .string(self.settings.gameAudioInput), "inputMuted": .bool(muted)])
        }
    }

    /// Shows or hides the webcam in every deck scene at once.
    public func toggleWebcam() {
        let show = !webcamOn
        let targets = items.flatMap { scene, list in
            list.filter { $0.source == settings.webcamSource }.map { (scene, $0.id) }
        }
        run {
            for (scene, id) in targets { try await self.setEnabled(scene, id, show) }
        }
    }

    /// Shows the webcam, the avatar or neither in every scene. The neon
    /// background behind them shows with either and hides with neither.
    public func setCameraMode(_ mode: CameraMode) {
        var changes: [(String, Int, Bool)] = []
        for (scene, list) in items {
            for item in list {
                let wanted: Bool
                switch item.source {
                case settings.webcamSource: wanted = mode == .camera
                case settings.avatarSource: wanted = mode == .avatar
                case settings.cameraBackgroundSource: wanted = mode != .off
                default: continue
                }
                if item.enabled != wanted { changes.append((scene, item.id, wanted)) }
            }
        }
        if mode == .avatar, !items.values.joined().contains(where: { $0.source == settings.avatarSource }) {
            show("OBS has no \"\(settings.avatarSource)\" source in the deck scenes", isError: true)
            return
        }
        // Show the new source before hiding the old, so the box is never empty.
        changes.sort { $0.2 && !$1.2 }
        run {
            for (scene, id, on) in changes { try await self.setEnabled(scene, id, on) }
            self.show(mode == .camera ? "Camera on" : mode == .avatar ? "Avatar on" : "Camera and avatar off")
        }
    }

    public func cycleCamera() {
        let all = CameraMode.allCases
        setCameraMode(all[(all.firstIndex(of: cameraMode)! + 1) % all.count])
    }

    /// Pulls a mood on the avatar; the same mood again clears it. Lasts
    /// `moodSeconds` unless that is 0.
    public func setMood(_ mood: AvatarMood?, toggle: Bool = true) {
        moodTask?.cancel()
        avatarMood = toggle && mood == avatarMood ? nil : mood
        updateAvatar()
        guard avatarMood != nil, settings.moodSeconds > 0 else { return }
        let seconds = settings.moodSeconds
        moodTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            avatarMood = nil
            updateAvatar()
        }
    }

    /// Works out the avatar's state from the mic, mute, scene and mood, and
    /// sends it to the overlay when it changes.
    private func updateAvatar(now: Date = Date()) {
        let (talking, shouting) = voice.update(level: rawMicLevel, at: now)
        let sleeping = settings.avatarSleepsOnBRB && programScene == settings.brbScene
        let next = AvatarState(
            style: settings.avatarStyle, level: (rawMicLevel * 50).rounded() / 50,
            talking: talking && !micMuted, shouting: shouting && !micMuted, muted: micMuted, sleeping: sleeping,
            expression: avatarMood?.rawValue)
        guard next != avatar else { return }
        avatar = next
        overlayPublisher?.publishAvatar(next)
    }

    /// Turns the webcam's background removal filter on or off.
    public func toggleBackgroundRemoval() {
        guard backgroundRemovalAvailable else {
            show("\(settings.webcamSource) has no \"\(settings.backgroundFilter)\" filter", isError: true)
            return
        }
        let on = !backgroundRemovalOn
        run {
            try await self.obs.request(
                "SetSourceFilterEnabled",
                [
                    "sourceName": .string(self.settings.webcamSource),
                    "filterName": .string(self.settings.backgroundFilter), "filterEnabled": .bool(on),
                ])
            self.show(on ? "Background removal on" : "Background removal off")
        }
    }

    public func setStreaming(_ on: Bool) {
        run { try await self.obs.request(on ? "StartStream" : "StopStream") }
    }

    public func setRecording(_ on: Bool) {
        run { try await self.obs.request(on ? "StartRecord" : "StopRecord") }
    }

    /// Mutes the mic and cuts to the BRB scene.
    public func panic() {
        replayRequestedAt = nil
        run {
            try await self.obs.request(
                "SetInputMute", ["inputName": .string(self.settings.micInput), "inputMuted": true])
            try await self.obs.request("SetCurrentProgramScene", ["sceneName": .string(self.settings.brbScene)])
            self.show("Panic: BRB on screen, mic muted")
        }
    }

    /// Shows an app's window (or the full desktop) in the Coding scene.
    public func selectView(_ target: ViewTarget) {
        let switchScene = settings.appButtonsSwitchScene
        if windows == nil {
            Task { await relay(.switchView(target, switchScene: switchScene)) }
        } else {
            Task { await performSwitch(target, switchScene: switchScene, explicit: true) }
        }
    }

    /// Called on the Mac whenever another app comes to the front.
    public func appActivated(bundleID: String) {
        guard connection == .connected, let app = settings.apps.first(where: { $0.bundleID == bundleID }) else {
            return
        }
        refreshWindows()
        // Auto-follow only takes apps with a window that may go on stream.
        if settings.autoFollow, currentView != .app(bundleID: app.bundleID), chooseWindow(app, explicit: false) != nil {
            Task { await performSwitch(.app(bundleID: bundleID), switchScene: false, explicit: false) }
        } else {
            Task { await trackCurrentApp() }
        }
    }

    // MARK: - Windows

    /// The stream screen's UUID; nil means any screen.
    public var streamDisplayUUID: String? {
        switch settings.streamScreen {
        case .desktopCapture: return desktopDisplayUUID
        case .display(let uuid): return uuid
        case .any: return nil
        }
    }

    /// Shows this window for its app until unpinned, whichever screen it's on.
    public func pin(_ window: AppWindow, bundleID: String) {
        pinnedWindows[bundleID] = window.id
        selectView(.app(bundleID: bundleID))
    }

    /// Goes back to picking the app's window automatically.
    public func unpin(bundleID: String) {
        pinnedWindows[bundleID] = nil
        Task { await trackCurrentApp() }
    }

    private func chooseWindow(_ app: CaptureApp, explicit: Bool) -> AppWindow? {
        WindowChoice.pick(
            from: appWindows[app.bundleID] ?? [], pinned: pinnedWindows[app.bundleID],
            streamDisplay: streamDisplayUUID, explicit: explicit)
    }

    private func refreshWindows() {
        guard let windows else { return }
        let latest = windows.windows(bundleIDs: settings.apps.map(\.bundleID))
        if latest != appWindows { appWindows = latest }
        for (bundleID, id) in pinnedWindows where latest[bundleID]?.contains(where: { $0.id == id }) != true {
            pinnedWindows[bundleID] = nil
            let name = settings.apps.first { $0.bundleID == bundleID }?.name ?? "App"
            show("Pinned \(name) window closed. Back to automatic.")
        }
    }

    /// Checks the deck apps' windows twice a second and keeps the shown
    /// app's capture on the window it should show.
    private func startTracking() {
        guard windows != nil, trackTask == nil else { return }
        trackTask = Task {
            while !Task.isCancelled {
                refreshWindows()
                await trackCurrentApp()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func trackCurrentApp() async {
        guard connection == .connected, busyView == nil, case .app(let bundleID)? = currentView,
            let app = settings.apps.first(where: { $0.bundleID == bundleID }),
            let window = chooseWindow(app, explicit: false), window.id != captureWindows[bundleID]
        else { return }
        do {
            try await ensureCapture(app, windowID: window.id)
        } catch {
            captureWindows[bundleID] = nil
        }
    }

    public func toggleAutoFollow() {
        var s = settings
        s.autoFollow.toggle()
        updateSettings(s)
        show(s.autoFollow ? "Auto-follow on" : "Auto-follow off")
    }

    public func runHotkey(_ action: HotkeyAction) {
        switch action {
        case .scene(let i): if scenes.indices.contains(i) { selectScene(scenes[i]) }
        case .app(let i): if settings.apps.indices.contains(i) { selectView(.app(bundleID: settings.apps[i].bundleID)) }
        case .desktop: selectView(.desktop)
        case .toggleMic: toggleMic()
        case .panic: panic()
        case .toggleAutoFollow: toggleAutoFollow()
        case .toggleBackgroundRemoval: toggleBackgroundRemoval()
        case .twitchMarker, .twitchPreset: onTwitchHotkey?(action)
        case .cycleCamera: cycleCamera()
        case .mood(let mood): setMood(mood)
        case .instantReplay: instantReplay()
        }
    }

    // MARK: - Window switching

    private func performSwitch(_ target: ViewTarget, switchScene: Bool, explicit: Bool) async {
        busyView = target
        defer { busyView = nil }
        do {
            let scene = settings.codingScene
            if items[scene] == nil { try await loadItems(scene) }
            guard let source = settings.source(for: target) else { throw DeckError.unknownApp }
            if case .app(let bundleID) = target, let app = settings.apps.first(where: { $0.bundleID == bundleID }) {
                refreshWindows()
                guard let window = chooseWindow(app, explicit: explicit) else {
                    throw (appWindows[bundleID] ?? []).isEmpty
                        ? DeckError.noWindow(app: app.name) : DeckError.noStreamWindow(app: app.name)
                }
                try await ensureCapture(app, windowID: window.id)
                if pinnedWindows[bundleID] == nil, let stream = streamDisplayUUID, window.displayUUID != stream {
                    show("\(app.name) has no window on the stream screen. Showing \(window.label).")
                }
            }
            let list = items[scene] ?? []
            guard let item = list.first(where: { $0.source == source }) else { throw DeckError.missingSource(source) }
            // Show the new capture before hiding the old one, so the frame is never empty.
            if !item.enabled { try await setEnabled(scene, item.id, true) }
            for other in list
            where other.id != item.id && other.enabled && settings.captureSources.contains(other.source) {
                try await setEnabled(scene, other.id, false)
            }
            if switchScene && programScene != scene {
                try await obs.request("SetCurrentProgramScene", ["sceneName": .string(scene)])
            }
        } catch {
            show(error)
        }
    }

    /// Makes sure the app's capture input exists in the Coding scene and
    /// points at the given window.
    private func ensureCapture(_ app: CaptureApp, windowID: Int) async throws {
        let scene = settings.codingScene
        let captureSettings: JSON = ["type": 1, "window": .int(windowID), "show_cursor": true]
        if items[scene]?.contains(where: { $0.source == app.inputName }) == true {
            let current = try await obs.request("GetInputSettings", ["inputName": .string(app.inputName)])
            let s = current["inputSettings"]
            if s?["window"]?.int != windowID || s?["type"]?.int != 1 {
                try await obs.request(
                    "SetInputSettings",
                    ["inputName": .string(app.inputName), "inputSettings": captureSettings, "overlay": true])
            }
            captureWindows[app.bundleID] = windowID
            return
        }

        let itemID: Int
        do {
            let created = try await obs.request(
                "CreateInput",
                [
                    "sceneName": .string(scene), "inputName": .string(app.inputName), "inputKind": "screen_capture",
                    "inputSettings": captureSettings, "sceneItemEnabled": false,
                ])
            itemID = created["sceneItemId"]?.int ?? 0
        } catch let OBSError.requestFailed(_, code, _) where code == OBSError.resourceAlreadyExists {
            // The input exists but isn't in the scene: point it at the window and add it.
            try await obs.request(
                "SetInputSettings",
                ["inputName": .string(app.inputName), "inputSettings": captureSettings, "overlay": true])
            let added = try await obs.request(
                "CreateSceneItem",
                ["sceneName": .string(scene), "sourceName": .string(app.inputName), "sceneItemEnabled": false])
            itemID = added["sceneItemId"]?.int ?? 0
        }

        let f = settings.captureFrame
        try await obs.request(
            "SetSceneItemTransform",
            [
                "sceneName": .string(scene), "sceneItemId": .int(itemID),
                "sceneItemTransform": [
                    "positionX": .double(f.x), "positionY": .double(f.y), "alignment": 5,
                    "boundsType": "OBS_BOUNDS_SCALE_INNER", "boundsAlignment": 0,
                    "boundsWidth": .double(f.width), "boundsHeight": .double(f.height),
                ],
            ])
        // Sit just above the full-desktop capture, so the webcam stays on top.
        if let desktop = items[scene]?.first(where: { $0.source == settings.desktopSource }) {
            try await obs.request(
                "SetSceneItemIndex",
                ["sceneName": .string(scene), "sceneItemId": .int(itemID), "sceneItemIndex": .int(desktop.index + 1)])
        }
        captureWindows[app.bundleID] = windowID
        try await loadItems(scene)
        recomputeDerived()
    }

    private func setEnabled(_ scene: String, _ id: Int, _ enabled: Bool) async throws {
        try await obs.request(
            "SetSceneItemEnabled",
            ["sceneName": .string(scene), "sceneItemId": .int(id), "sceneItemEnabled": .bool(enabled)])
        if let i = items[scene]?.firstIndex(where: { $0.id == id }) {
            items[scene]?[i].enabled = enabled
            recomputeDerived()
        }
    }

    // MARK: - Overlay text

    public func updateOverlay(_ state: OverlayState) {
        applyOverlay(state, relay: overlayPublisher == nil)
    }

    private func applyOverlay(_ state: OverlayState, relay shouldRelay: Bool) {
        overlay = state
        persistence.save(state, key: DeckPersistence.Key.overlay)
        if let overlayPublisher {
            overlayPublisher.publish(state.cleaned)
        } else if shouldRelay {
            Task { await relay(.setOverlay(state.cleaned)) }
        }
    }

    // MARK: - Settings

    public func updateSettings(_ new: DeckSettings) {
        let old = settings
        settings = new
        persistence.save(new, key: DeckPersistence.Key.settings)
        if old.scenePrefix != new.scenePrefix || old.codingScene != new.codingScene {
            Task { await refreshAll() }
        } else {
            recomputeDerived()
            mergeHotkeys()
            if old.webcamSource != new.webcamSource || old.backgroundFilter != new.backgroundFilter {
                Task { await refreshBackgroundFilter() }
            }
            if old.desktopSource != new.desktopSource { Task { await refreshDesktopDisplay() } }
            voice.talkDB = new.avatarTalkDB
            voice.shoutDB = new.avatarShoutDB
            updateAvatar()
            if old.apps != new.apps { refreshWindows() }
        }
    }

    public func updateConnection(_ new: ConnectionSettings, password: String?) {
        connectionSettings = new
        persistence.save(new, key: DeckPersistence.Key.connection)
        if let password { PasswordStore.write(password) }
        reconnect()
    }

    /// Sets an action's combo; a combo can only belong to one action.
    public func setHotkey(_ action: HotkeyAction, combo: KeyCombo?) {
        var list = hotkeys
        if let combo {
            for i in list.indices where list[i].combo == combo { list[i].combo = nil }
        }
        if let i = list.firstIndex(where: { $0.action == action }) {
            list[i].combo = combo
        } else {
            list.append(HotkeyBinding(action: action, combo: combo))
        }
        saveHotkeys(list)
    }

    public func resetHotkeys() {
        saveHotkeys(
            HotkeyBinding.defaults(
                sceneCount: max(scenes.count, 1), appCount: settings.apps.count, presetCount: twitchPresetNames.count))
    }

    private func mergeHotkeys() {
        guard !scenes.isEmpty else { return }
        let merged = HotkeyBinding.merge(
            saved: hotkeys, sceneCount: scenes.count, appCount: settings.apps.count,
            presetCount: twitchPresetNames.count)
        if merged != hotkeys { saveHotkeys(merged) }
    }

    private func saveHotkeys(_ list: [HotkeyBinding]) {
        hotkeys = list
        persistence.save(list, key: DeckPersistence.Key.hotkeys)
        onHotkeysChanged?(list)
    }

    /// A readable label for a hotkey action.
    public func label(for action: HotkeyAction) -> String {
        switch action {
        case .scene(let i):
            return scenes.indices.contains(i) ? "Scene: \(settings.displayName(forScene: scenes[i]))" : "Scene \(i + 1)"
        case .app(let i):
            return settings.apps.indices.contains(i) ? "Show \(settings.apps[i].name)" : "App \(i + 1)"
        case .desktop: return "Show full desktop"
        case .toggleMic: return "Mute / unmute mic"
        case .panic: return "Panic (BRB + mute)"
        case .toggleAutoFollow: return "Toggle auto-follow"
        case .toggleBackgroundRemoval: return "Toggle background removal"
        case .twitchMarker: return "Twitch: stream marker"
        case .cycleCamera: return "Camera / avatar / off"
        case .mood(let mood): return "Avatar mood: \(mood.name)"
        case .instantReplay: return "Instant replay"
        case .twitchPreset(let i):
            return twitchPresetNames.indices.contains(i) ? "Twitch preset: \(twitchPresetNames[i])" : "Twitch preset \(i + 1)"
        }
    }

    // MARK: - Notices

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await action() } catch { show(error) }
        }
    }

    private func show(_ error: Error) {
        show(error.localizedDescription, isError: true)
    }

    public func show(_ text: String, isError: Bool = false) {
        let n = DeckNotice(text, isError: isError)
        notice = n
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(isError ? 5 : 3))
            if !Task.isCancelled, notice?.id == n.id { notice = nil }
        }
    }
}

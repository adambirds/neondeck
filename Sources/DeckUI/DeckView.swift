import DeckCore
import OBSKit
import SwiftUI
import TwitchKit

/// The whole deck: header, scene grid, coding view, audio, broadcast
/// controls and the overlay text editor.
public struct DeckView: View {
    @Bindable var store: DeckStore
    let twitch: TwitchStore?
    let appIcon: (String) -> Image?
    let showHotkeys: Bool

    @State private var tab = Tab.deck
    @AppStorage("showChatSidebar") private var showChatSidebar = true

    enum Tab: String, CaseIterable {
        case deck = "Deck"
        case chat = "Chat"
        case overlay = "Overlay text"
        case twitch = "Twitch"
        case history = "History"

        var needsTwitch: Bool { self == .chat || self == .twitch || self == .history }
    }

    /// Signed in to Twitch, so chat can show.
    private var chatTwitch: TwitchStore? {
        guard let twitch, twitch.user != nil else { return nil }
        return twitch
    }

    public init(
        store: DeckStore, twitch: TwitchStore? = nil, appIcon: @escaping (String) -> Image? = { _ in nil },
        showHotkeys: Bool = true
    ) {
        self.store = store
        self.twitch = twitch
        self.appIcon = appIcon
        self.showHotkeys = showHotkeys
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            NeonBackdrop()
            VStack(spacing: 18) {
                header
                ForEach(store.warnings) { warningBar($0) }
                if let offer = twitch?.presetOffer { presetOfferBar(offer) }
                if tab == .twitch, let twitch {
                    TwitchView(twitch: twitch, deck: store, hint: hint)
                } else if tab == .chat, let twitch {
                    if twitch.user != nil {
                        ChatTabView(twitch: twitch) { tab = .twitch }
                    } else {
                        TwitchView(twitch: twitch, deck: store, hint: hint)
                    }
                } else if tab == .history, let twitch {
                    HistoryView(sessions: twitch.sessions)
                } else if tab == .deck {
                    HStack(alignment: .top, spacing: 20) {
                        deckGrid
                        if showChatSidebar, let twitch = chatTwitch {
                            ChatSidebar(twitch: twitch) { tab = .twitch }
                                .frame(width: 300)
                        }
                    }
                } else {
                    OverlayEditorView(store: store)
                }
            }
            .padding(20)
            if let notice = store.notice {
                Text(notice.text)
                    .font(Neon.body(13, weight: .bold))
                    .foregroundStyle(notice.isError ? Color.white : Color.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(ChamferShape(cut: 8).fill(notice.isError ? Neon.red : Neon.cyan))
                    .shadow(color: (notice.isError ? Neon.red : Neon.cyan).opacity(0.7), radius: 12)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(notice.id)
            }
        }
        .animation(.spring(duration: 0.3), value: store.notice)
        .animation(.easeInOut(duration: 0.2), value: store.warnings)
        .sheet(item: $store.preflight) { report in
            PreflightSheet(report: report, store: store)
        }
        .sheet(
            item: Binding(
                get: { twitch?.sessions.justEnded }, set: { if $0 == nil { twitch?.sessions.justEnded = nil } })
        ) { session in
            RecapSheet(session: session) { twitch?.sessions.justEnded = nil }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Deck grid

    private var deckGrid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                scenesSection
                codingSection
                cameraSection
                HStack(alignment: .top, spacing: 22) {
                    audioSection
                    broadcastSection
                }
                HealthSection(stream: store.stream, health: store.health)
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
        .disabled(!store.connection.isConnected)
        .opacity(store.connection.isConnected ? 1 : 0.35)
        .overlay { if !store.connection.isConnected { connectionPanel } }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 0) {
                Text("NEON").foregroundStyle(Neon.cyan).shadow(color: Neon.cyan, radius: 8)
                Text("DECK").foregroundStyle(Neon.magenta).shadow(color: Neon.magenta, radius: 8)
            }
            .font(Neon.display(24, weight: .black))
            .tracking(2)

            connectionChip
            if store.stream.active {
                StatusChip(text: "LIVE \(store.stream.timecode)", color: Neon.red, pulsing: true)
            }
            if store.record.active {
                StatusChip(text: "REC \(store.record.timecode)", color: Neon.magenta, pulsing: true)
            }
            switch store.health.level(stream: store.stream) {
            case .bad: StatusChip(text: "STREAM HEALTH", color: Neon.red, pulsing: true)
            case .warning: StatusChip(text: "STREAM HEALTH", color: Neon.yellow)
            case .good: EmptyView()
            }
            if let twitch, twitch.user != nil {
                if let viewers = twitch.viewers {
                    StatusChip(text: "\(viewers) WATCHING", color: Neon.violet)
                }
                if let followers = twitch.followers {
                    StatusChip(text: "\(followers) FOLLOWERS", color: Neon.cyan)
                }
            }
            Spacer()
            if tab == .deck, chatTwitch != nil {
                Button {
                    showChatSidebar.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                        .foregroundStyle(showChatSidebar ? Neon.violet : Neon.dim)
                }
                .buttonStyle(.borderless)
                .help(showChatSidebar ? "Hide chat" : "Show chat")
            }
            Picker("", selection: $tab) {
                ForEach(Tab.allCases.filter { !$0.needsTwitch || twitch != nil }, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: twitch == nil ? 220 : 460)
        }
    }

    /// A problem that stays on screen until it clears. It never takes focus.
    private func warningBar(_ warning: DeckWarning) -> some View {
        let symbol: String
        switch warning.kind {
        case .network: symbol = "wifi.exclamationmark"
        case .micMuted: symbol = "mic.slash.fill"
        case .capture: symbol = "tv.slash"
        }
        return HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Neon.red)
            Text(warning.title).font(Neon.body(13, weight: .bold))
            Text(warning.detail).font(Neon.body(12)).foregroundStyle(Neon.dim).lineLimit(2)
            Spacer()
            if warning.kind == .micMuted {
                Button("Unmute") { store.toggleMic() }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.red)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
        .overlay(ChamferShape(cut: 8).stroke(Neon.red, lineWidth: 1.5))
        .shadow(color: Neon.red.opacity(0.5), radius: 10)
        .transition(.opacity)
    }

    private func presetOfferBar(_ preset: TwitchPreset) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Neon.violet)
            Text("Switch Twitch to the \"\(preset.name)\" preset?").font(Neon.body(13, weight: .bold))
            Text(preset.title).font(Neon.body(12)).foregroundStyle(Neon.dim).lineLimit(1)
            Spacer()
            Button("Not now") { twitch?.dismissOffer() }
            Button("Apply") { twitch?.applyPreset(preset) }
                .buttonStyle(.borderedProminent)
                .tint(Neon.violet)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
        .overlay(ChamferShape(cut: 8).stroke(Neon.violet, lineWidth: 1.5))
        .shadow(color: Neon.violet.opacity(0.5), radius: 10)
    }

    private var connectionChip: some View {
        switch store.connection {
        case .connected: return StatusChip(text: "OBS", color: Neon.green)
        case .connecting: return StatusChip(text: "CONNECTING", color: Neon.yellow, pulsing: true)
        case .disconnected, .failed: return StatusChip(text: "OFFLINE", color: Neon.red)
        }
    }

    private var connectionPanel: some View {
        VStack(spacing: 12) {
            Image(systemName: "bolt.horizontal.circle").font(.system(size: 40)).foregroundStyle(Neon.yellow)
            Text("WAITING FOR OBS").font(Neon.display(16, weight: .heavy)).tracking(2)
            if case .failed(let message) = store.connection {
                Text(message).font(Neon.body(13)).foregroundStyle(Neon.dim).multilineTextAlignment(.center)
            }
            Text("Retrying every few seconds.").font(Neon.mono(11)).foregroundStyle(Neon.dim)
            Button("Retry now") { store.reconnect() }
                .buttonStyle(.borderedProminent)
                .tint(Neon.cyan)
        }
        .padding(28)
        .background(ChamferShape().fill(Neon.panel))
        .overlay(ChamferShape().stroke(Neon.yellow.opacity(0.6), lineWidth: 1.5))
    }

    // MARK: - Sections

    private func hint(_ action: HotkeyAction) -> String? {
        guard showHotkeys else { return nil }
        return store.hotkeys.first { $0.action == action }?.combo?.displayString
    }

    private var scenesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "SCENES", accent: Neon.cyan)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
                ForEach(Array(store.scenes.enumerated()), id: \.element) { i, scene in
                    let name = store.settings.displayName(forScene: scene)
                    NeonTile(
                        title: name, icon: .symbol(DeckFormat.symbol(forScene: name)),
                        accent: Neon.cycle[i % Neon.cycle.count], active: store.programScene == scene,
                        hint: hint(.scene(i))
                    ) { store.selectScene(scene) }
                }
            }
        }
    }

    private var codingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "CODING VIEW", accent: Neon.magenta,
                trailing: AnyView(
                    Toggle(isOn: Binding(get: { store.settings.autoFollow }, set: { _ in store.toggleAutoFollow() })) {
                        Text("AUTO-FOLLOW" + (hint(.toggleAutoFollow).map { "  \($0)" } ?? ""))
                            .font(Neon.mono(11, weight: .bold))
                            .foregroundStyle(store.settings.autoFollow ? Neon.magenta : Neon.dim)
                    }
                    .toggleStyle(.switch)
                    .tint(Neon.magenta)
                    .controlSize(.small)
                    .help("Show whichever deck app you switch to")))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
                ForEach(Array(store.settings.apps.enumerated()), id: \.element.id) { i, app in
                    let target = ViewTarget.app(bundleID: app.bundleID)
                    let pinned = store.pinnedWindows[app.bundleID]
                    let active = store.currentView == target
                    NeonTile(
                        title: app.name, icon: appIcon(app.bundleID).map(TileIcon.image) ?? .symbol("macwindow"),
                        accent: Neon.magenta, active: active, busy: store.busyView == target,
                        hint: hint(.app(i)), action: { store.selectView(target) }
                    ) {
                        if pinned != nil {
                            Label("PINNED", systemImage: "pin.fill")
                                .font(Neon.mono(9, weight: .bold))
                                .foregroundStyle(active ? Color.black.opacity(0.7) : Neon.magenta)
                        }
                    }
                    .contextMenu { if store.canSwitchWindows { windowMenu(app) } }
                    .help(store.canSwitchWindows ? "Right-click to pin one of its windows" : "")
                }
                NeonTile(
                    title: "Full desktop", icon: .symbol("display"), accent: Neon.violet,
                    active: store.currentView == .desktop, busy: store.busyView == .desktop, hint: hint(.desktop)
                ) { store.selectView(.desktop) }
            }
        }
    }

    /// Lists an app's windows so one can be pinned to the stream.
    @ViewBuilder
    private func windowMenu(_ app: CaptureApp) -> some View {
        let windows = (store.appWindows[app.bundleID] ?? []).filter(\.onScreen)
        let pinned = store.pinnedWindows[app.bundleID]
        if windows.isEmpty {
            Text("No open \(app.name) windows")
        } else {
            Section("Pin a window on stream") {
                ForEach(windows) { window in
                    Button {
                        store.pin(window, bundleID: app.bundleID)
                    } label: {
                        if window.id == pinned {
                            Label(window.label, systemImage: "pin.fill")
                        } else {
                            Text(window.label)
                        }
                    }
                }
            }
        }
        if pinned != nil {
            Divider()
            Button("Unpin: pick the window automatically") { store.unpin(bundleID: app.bundleID) }
        }
    }

    private var cameraSection: some View {
        let modes: [(CameraMode, String, String, Color)] = [
            (.camera, "Camera", "web.camera.fill", Neon.cyan),
            (.avatar, "Avatar", "cpu", Neon.magenta),
            (.off, "Off", "video.slash.fill", Neon.red),
        ]
        let moods: [(AvatarMood, String)] = [
            (.happy, "face.smiling.inverse"), (.shocked, "exclamationmark.2"), (.angry, "flame.fill"),
            (.smug, "sunglasses.fill"),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: "CAMERA + AVATAR", accent: Neon.cyan,
                trailing: hint(.cycleCamera).map { combo in
                    AnyView(Text("CYCLE \(combo)").font(Neon.mono(11, weight: .bold)).foregroundStyle(Neon.dim))
                })
            HStack(spacing: 12) {
                ForEach(modes, id: \.0) { mode, title, symbol, accent in
                    NeonTile(
                        title: title, icon: .symbol(symbol), accent: accent, active: store.cameraMode == mode, height: 76
                    ) { store.setCameraMode(mode) }
                }
                Rectangle().fill(Neon.dim.opacity(0.3)).frame(width: 1, height: 60)
                ForEach(moods, id: \.0) { mood, symbol in
                    NeonTile(
                        title: mood.name, icon: .symbol(symbol), accent: Neon.yellow, active: store.avatarMood == mood,
                        hint: hint(.mood(mood)), height: 76
                    ) { store.setMood(mood) }
                    .disabled(store.cameraMode != .avatar)
                    .opacity(store.cameraMode == .avatar ? 1 : 0.4)
                }
            }
        }
    }

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "AUDIO", accent: Neon.green)
            HStack(spacing: 12) {
                NeonTile(
                    title: store.micMuted ? "Mic muted" : "Mic",
                    icon: .symbol(store.micMuted ? "mic.slash.fill" : "mic.fill"),
                    accent: store.micMuted ? Neon.red : Neon.green, active: store.micMuted, hint: hint(.toggleMic),
                    height: 104, action: store.toggleMic
                ) { MeterBar(level: store.micLevel, muted: store.micMuted).padding(.horizontal, 6) }
                NeonTile(
                    title: store.gameAudioMuted ? "Game muted" : "Game audio",
                    icon: .symbol(store.gameAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"),
                    accent: store.gameAudioMuted ? Neon.red : Neon.green, active: store.gameAudioMuted, height: 104,
                    action: store.toggleGameAudio
                ) { MeterBar(level: store.gameLevel, muted: store.gameAudioMuted).padding(.horizontal, 6) }
                if store.backgroundRemovalAvailable {
                    NeonTile(
                        title: store.backgroundRemovalOn ? "BG removed" : "BG shown",
                        icon: .symbol(store.backgroundRemovalOn ? "person.and.background.dotted" : "photo"),
                        accent: Neon.cyan, active: store.backgroundRemovalOn, hint: hint(.toggleBackgroundRemoval),
                        height: 104, action: store.toggleBackgroundRemoval
                    )
                    .help("Turn the webcam's background removal on or off")
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var broadcastSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "BROADCAST", accent: Neon.red)
            HoldButton(
                title: store.stream.active ? "End stream" : store.preflightRunning ? "Checking…" : "Go live",
                subtitle: store.stream.active
                    ? "Live for \(store.stream.timecode). Hold to stop."
                    : "Hold to check, then go live",
                symbol: "dot.radiowaves.left.and.right", accent: Neon.red, active: store.stream.active
            ) {
                if store.stream.active { store.setStreaming(false) } else { store.goLive() }
            }
            HoldButton(
                title: store.record.active ? "Stop recording" : "Record",
                subtitle: store.record.active ? "Recording \(store.record.timecode)" : "Hold to start recording",
                symbol: "record.circle", accent: Neon.magenta, active: store.record.active
            ) { store.setRecording(!store.record.active) }
            HStack(spacing: 12) {
                NeonTile(
                    title: store.replayPlaying ? "End replay" : "Instant replay",
                    icon: .symbol(store.replayPlaying ? "stop.fill" : "gobackward"), accent: Neon.cyan,
                    active: store.replayPlaying, hint: hint(.instantReplay), height: 64, action: store.instantReplay
                ) {
                    Text(!store.replayAvailable ? "OFF IN OBS" : store.replayBufferActive ? "BUFFER ON" : "BUFFER IDLE")
                        .font(Neon.mono(9, weight: .bold))
                        .foregroundStyle(store.replayPlaying ? Color.black.opacity(0.7) : Neon.dim)
                }
                .help("Play the last moments of the stream, then go back")
                NeonTile(
                    title: "Panic", icon: .symbol("exclamationmark.octagon.fill"), accent: Neon.yellow,
                    hint: hint(.panic), height: 64, action: store.panic)
                .help("Cut to BRB and mute the mic")
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// What the Go Live check found, with a way to fix or go live anyway.
struct PreflightSheet: View {
    let report: PreflightReport
    let store: DeckStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "BEFORE YOU GO LIVE", accent: Neon.yellow)
            ForEach(report.items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(item.ok ? Neon.green : Neon.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(Neon.body(13, weight: .bold))
                        if !item.detail.isEmpty {
                            Text(item.detail).font(Neon.body(12)).foregroundStyle(Neon.dim).lineLimit(2)
                        }
                    }
                    Spacer()
                    if !item.ok {
                        switch item.id {
                        case "mic": Button("Unmute") { store.toggleMic() }
                        case "capture": Button("Restart capture") { store.restartGameCapture() }
                        default: EmptyView()
                        }
                    }
                }
            }
            HStack {
                Button("Cancel") { store.preflight = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Check again") {
                    store.preflight = nil
                    store.goLive()
                }
                Button("Go live anyway") { store.goLiveAnyway() }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.red)
            }
            .padding(.top, 6)
        }
        .padding(22)
        .frame(width: 460)
        .background(Neon.panel)
        .preferredColorScheme(.dark)
    }
}

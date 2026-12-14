import AppKit
import DeckCore
import MacSupport
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let updates: Updates

    var body: some View {
        TabView {
            ConnectionSettingsView(model: model)
                .tabItem { Label("Connection", systemImage: "bolt.horizontal") }
            AppsSettingsView(store: model.store)
                .tabItem { Label("Apps", systemImage: "macwindow.on.rectangle") }
            HotkeySettingsView(model: model)
                .tabItem { Label("Hotkeys", systemImage: "keyboard") }
            SourcesSettingsView(store: model.store)
                .tabItem { Label("OBS names", systemImage: "list.bullet.rectangle") }
            AvatarSettingsView(store: model.store)
                .tabItem { Label("Avatar", systemImage: "cpu") }
            TwitchSettingsView(twitch: model.twitch)
                .tabItem { Label("Twitch", systemImage: "dot.radiowaves.left.and.right") }
            UpdatesSettingsView(updates: updates)
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
        }
        .frame(width: 560, height: 460)
    }
}

// MARK: - Updates
struct UpdatesSettingsView: View {
    let updates: Updates
    @State private var automatic = false

    var body: some View {
        Form {
            Section {
                LabeledContent(AppFlavour.isDev ? "NeonDeck Dev" : "NeonDeck", value: Updates.versionText)
                if updates.isAvailable {
                    Toggle("Install updates automatically", isOn: $automatic)
                        .onChange(of: automatic) { _, on in updates.automaticallyUpdates = on }
                    Text("NeonDeck checks GitHub for a new release every few hours. Updates install when you quit, never mid-stream.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Check for Updates…") { updates.checkForUpdates() }
                        .disabled(!updates.canCheck)
                } else {
                    Text("Local builds don't update themselves. Install NeonDeck from the latest GitHub release to get updates.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Updates")
            }
        }
        .formStyle(.grouped)
        .onAppear { automatic = updates.automaticallyUpdates }
    }
}

// MARK: - Connection

struct ConnectionSettingsView: View {
    let model: AppModel
    @State private var settings = ConnectionSettings()
    @State private var password = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                Toggle("Use this Mac's OBS WebSocket settings", isOn: $settings.useLocalOBSConfig)
                if settings.useLocalOBSConfig {
                    Text(
                        LocalOBSConfig.endpoint() == nil
                            ? "Couldn't read OBS's WebSocket config. Turn this off and enter the details."
                            : "Reads the port and password from OBS, so nothing to set up."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    TextField("Host", text: $settings.host)
                    TextField("Port", value: $settings.port, format: .number.grouping(.never))
                    SecureField("Password (kept in the Keychain)", text: $password)
                }
                HStack {
                    Text("Status: \(statusText)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Save and reconnect") {
                        model.store.updateConnection(settings, password: settings.useLocalOBSConfig ? nil : password)
                    }
                }
            } header: {
                Text("OBS")
            }
            Section {
                if let error = model.overlayServerError {
                    Text(error).foregroundStyle(.red)
                } else {
                    Text("Live overlay text on 127.0.0.1:\(String(OverlayServer.defaultPort)). Overlays connected: \(model.overlayClients)")
                }
            } header: {
                Text("Overlay link")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            guard !loaded else { return }
            settings = model.store.connectionSettings
            password = PasswordStore.read() ?? ""
            loaded = true
        }
    }

    private var statusText: String {
        switch model.store.connection {
        case .connected: return "connected"
        case .connecting: return "connecting…"
        case .disconnected: return "disconnected"
        case .failed(let message): return message
        }
    }
}

// MARK: - Apps

struct AppsSettingsView: View {
    let store: DeckStore
    @State private var screens: [ScreenInfo] = []
    @State private var titlesAllowed = false

    var body: some View {
        Form {
            Section {
                ForEach(Array(store.settings.apps.enumerated()), id: \.element.id) { i, app in
                    HStack {
                        if let icon = AppCatalog.icon(bundleID: app.bundleID) {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                        }
                        TextField(
                            "Name",
                            text: Binding(
                                get: { app.name },
                                set: { name in edit { $0.apps[i].name = name } }))
                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Button { edit { $0.apps.swapAt(i, i - 1) } } label: { Image(systemName: "arrow.up") }
                            .disabled(i == 0)
                        Button { edit { $0.apps.swapAt(i, i + 1) } } label: { Image(systemName: "arrow.down") }
                            .disabled(i == store.settings.apps.count - 1)
                        Button { edit { $0.apps.remove(at: i) } } label: { Image(systemName: "minus.circle") }
                    }
                    .buttonStyle(.borderless)
                }
                Menu("Add a running app") {
                    ForEach(AppCatalog.runningApps().filter { e in !store.settings.apps.contains { $0.bundleID == e.bundleID } }) { entry in
                        Button(entry.name) {
                            edit { $0.apps.append(CaptureApp(bundleID: entry.bundleID, name: entry.name)) }
                        }
                    }
                }
            } header: {
                Text("Coding view apps")
            } footer: {
                Text(
                    "Each app gets its own OBS capture, \"Cap <name>\", made the first time you pick it. Renaming an app makes a new one; delete the old capture in OBS if you like."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                Toggle(
                    "App buttons also switch to the Coding scene",
                    isOn: Binding(
                        get: { store.settings.appButtonsSwitchScene },
                        set: { on in edit { $0.appButtonsSwitchScene = on } }))
                Toggle(
                    "Auto-follow: show whichever deck app I switch to",
                    isOn: Binding(get: { store.settings.autoFollow }, set: { on in edit { $0.autoFollow = on } }))
            }
            Section {
                Picker(
                    "Stream screen",
                    selection: Binding(get: { store.settings.streamScreen }, set: { v in edit { $0.streamScreen = v } })
                ) {
                    Text("The screen \"\(store.settings.desktopSource)\" shows\(desktopScreenName.map { " (\($0))" } ?? "")")
                        .tag(StreamScreen.desktopCapture)
                    ForEach(screens) { screen in
                        Text(screen.name).tag(StreamScreen.display(uuid: screen.uuid))
                    }
                    Text("Any screen").tag(StreamScreen.any)
                }
                HStack {
                    Text("Window titles in the pin menu")
                    Spacer()
                    if titlesAllowed {
                        Text("On").foregroundStyle(.secondary)
                    } else {
                        Button("Allow…") {
                            WindowFinder.requestTitleAccess()
                            titlesAllowed = WindowFinder.canReadTitles
                        }
                    }
                }
            } header: {
                Text("Screens and windows")
            } footer: {
                Text(
                    "App buttons and auto-follow show the app's front window on the stream screen, so windows on your other screens stay off stream. Right-click an app on the deck to pin any of its windows, on any screen, until you unpin it. Window titles need Screen Recording permission; without it the menu shows each window's size."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            screens = WindowFinder.screens()
            titlesAllowed = WindowFinder.canReadTitles
        }
    }

    private var desktopScreenName: String? {
        screens.first { $0.uuid == store.desktopDisplayUUID }?.name
    }

    private func edit(_ change: (inout DeckSettings) -> Void) {
        var s = store.settings
        change(&s)
        store.updateSettings(s)
    }
}

// MARK: - Avatar

struct AvatarSettingsView: View {
    let store: DeckStore

    var body: some View {
        Form {
            Section {
                Picker("Avatar", selection: binding(\.avatarStyle)) {
                    Text("Neon bot").tag("robot")
                    Text("Combat penguin").tag("penguin")
                    Text("Adam").tag("adam")
                }
                LabeledContent("Mic now") {
                    LevelBar(
                        level: store.avatar.level, talk: VoiceDetector.level(forDB: store.settings.avatarTalkDB),
                        shout: VoiceDetector.level(forDB: store.settings.avatarShoutDB))
                }
                LabeledContent("State") {
                    Text(stateText).foregroundStyle(.secondary)
                }
                slider("Talking above", \.avatarTalkDB, range: -60...(-10))
                slider("Shouting above", \.avatarShoutDB, range: -40...0)
            } header: {
                Text("Voice")
            } footer: {
                Text(
                    "Uses the mic's average loudness after OBS's filters, so add Noise Suppression to the mic in OBS. Sound has to last about a tenth of a second to count, so key clicks and bumps are ignored. Speak normally and set \"Talking above\" just under where the meter sits."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                Stepper(
                    store.settings.moodSeconds == 0 ? "Moods stay until cleared" : "Moods last \(Int(store.settings.moodSeconds)) s",
                    value: binding(\.moodSeconds), in: 0...30, step: 1)
                Toggle("Fall asleep on the BRB scene", isOn: binding(\.avatarSleepsOnBRB))
                Toggle("React to Twitch follows, subs, bits and raids", isOn: binding(\.avatarHappyOnFollow))
            } header: {
                Text("Moods")
            }
        }
        .formStyle(.grouped)
    }

    private var stateText: String {
        let a = store.avatar
        if a.sleeping { return "Asleep" }
        if a.muted { return "Muted" }
        if a.shouting { return "Shouting" }
        if a.talking { return "Talking" }
        return "Quiet"
    }

    private func binding<T>(_ key: WritableKeyPath<DeckSettings, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: key] },
            set: { value in
                var s = store.settings
                s[keyPath: key] = value
                store.updateSettings(s)
            })
    }

    private func slider(_ title: String, _ key: WritableKeyPath<DeckSettings, Double>, range: ClosedRange<Double>)
        -> some View
    {
        LabeledContent(title) {
            HStack {
                Slider(value: binding(key), in: range, step: 1)
                Text("\(Int(store.settings[keyPath: key])) dB").monospacedDigit().frame(width: 56, alignment: .trailing)
            }
        }
    }
}

/// A level meter with marks for the talk and shout thresholds.
struct LevelBar: View {
    let level: Double
    let talk: Double
    let shout: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.35))
                RoundedRectangle(cornerRadius: 3)
                    .fill(level >= shout ? Color.pink : level >= talk ? Color.green : Color.gray)
                    .frame(width: geo.size.width * level)
                Rectangle().fill(Color.green).frame(width: 2).offset(x: geo.size.width * talk)
                Rectangle().fill(Color.pink).frame(width: 2).offset(x: geo.size.width * shout)
            }
        }
        .frame(width: 220, height: 12)
    }
}

// MARK: - Twitch

struct TwitchSettingsView: View {
    let twitch: TwitchStore
    @State private var clientID = ""

    var body: some View {
        Form {
            Section {
                TextField("Client ID", text: $clientID)
                    .font(.system(.body, design: .monospaced))
                HStack {
                    Spacer()
                    Button("Save") { edit { $0.clientID = clientID.trimmingCharacters(in: .whitespaces) } }
                        .disabled(clientID.trimmingCharacters(in: .whitespaces) == twitch.settings.clientID)
                }
            } header: {
                Text("Twitch app")
            } footer: {
                Text(
                    "Register an app at dev.twitch.tv/console with Client Type \"Public\" and OAuth redirect URL http://localhost, then paste its Client ID. No secret is needed."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                switch twitch.auth {
                case .signedIn(let user):
                    HStack {
                        Text("Signed in as \(user.displayName)")
                        Spacer()
                        Button("Sign out") { twitch.signOut() }
                    }
                case .waitingForApproval(let code):
                    Text("Waiting for approval of code \(code.userCode). See the Twitch tab.")
                case .connecting:
                    Text("Connecting…")
                case .signedOut:
                    HStack {
                        Text("Not signed in")
                        Spacer()
                        Button("Sign in with Twitch") { twitch.signIn() }
                            .disabled(twitch.settings.clientID.isEmpty)
                    }
                }
            } header: {
                Text("Account")
            } footer: {
                Text("The sign-in is kept in your Keychain. Twitch ends it after 30 days without NeonDeck running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle(
                    "Offer a preset when OBS switches to its scene",
                    isOn: Binding(get: { twitch.settings.offerPresetOnScene }, set: { on in edit { $0.offerPresetOnScene = on } }))
                Toggle(
                    "Copy the Twitch category into the overlays' \"Now playing\"",
                    isOn: Binding(get: { twitch.settings.syncNowPlaying }, set: { on in edit { $0.syncNowPlaying = on } }))
            }
            Section {
                Toggle(
                    "Play a sound for new chat messages",
                    isOn: Binding(get: { twitch.settings.chatSound }, set: { on in edit { $0.chatSound = on } }))
                HStack {
                    Picker(
                        "Sound",
                        selection: Binding(
                            get: { twitch.settings.chatSoundName }, set: { name in edit { $0.chatSoundName = name } })
                    ) {
                        ForEach(TwitchSettings.chatSounds, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Play") { NSSound(named: NSSound.Name(twitch.settings.chatSoundName))?.play() }
                }
                .disabled(!twitch.settings.chatSound)
                Toggle(
                    "Show follows, subs, bits and raids on the alerts overlay",
                    isOn: Binding(get: { twitch.settings.alertsOnStream }, set: { on in edit { $0.alertsOnStream = on } }))
            } header: {
                Text("Chat and alerts")
            } footer: {
                Text(
                    "Your own messages don't make a sound. If OBS captures your Mac's desktop audio, viewers hear the chat sound too. The alerts overlay is alerts.html in the overlays folder."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { clientID = twitch.settings.clientID }
    }

    private func edit(_ change: (inout TwitchSettings) -> Void) {
        var s = twitch.settings
        change(&s)
        twitch.updateSettings(s)
    }
}

// MARK: - Hotkeys

struct HotkeySettingsView: View {
    let model: AppModel
    @State private var recording: HotkeyAction?
    @State private var monitor: Any?

    var body: some View {
        Form {
            Section {
                ForEach(model.store.hotkeys) { binding in
                    HStack {
                        Text(model.store.label(for: binding.action))
                        if model.failedHotkeys.contains(binding.action) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                                .help("Another app already uses this combo")
                        }
                        Spacer()
                        Button {
                            recording == binding.action ? stopRecording() : startRecording(binding.action)
                        } label: {
                            Text(
                                recording == binding.action
                                    ? "Press keys…" : (binding.combo?.displayString ?? "Not set")
                            )
                            .font(.system(.body, design: .monospaced))
                            .frame(minWidth: 90)
                        }
                        Button {
                            model.store.setHotkey(binding.action, combo: nil)
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                        .disabled(binding.combo == nil)
                    }
                }
            } header: {
                Text("Global hotkeys (work in any app)")
            } footer: {
                Text("Click a combo, then press new keys. Needs ⌃, ⌥ or ⌘. Esc cancels.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Reset to defaults") { model.store.resetHotkeys() }
        }
        .formStyle(.grouped)
        .onDisappear { stopRecording() }
    }

    private func startRecording(_ action: HotkeyAction) {
        stopRecording()
        recording = action
        model.pauseHotkeys(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {  // Esc
                stopRecording()
                return nil
            }
            let combo = KeyCombo(keyCode: UInt32(event.keyCode), modifiers: carbonModifiers(event.modifierFlags))
            guard combo.isUsable else { return nil }
            model.store.setHotkey(action, combo: combo)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording != nil {
            recording = nil
            model.pauseHotkeys(false)
        }
    }

    private func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= KeyCombo.command }
        if flags.contains(.option) { m |= KeyCombo.option }
        if flags.contains(.control) { m |= KeyCombo.control }
        if flags.contains(.shift) { m |= KeyCombo.shift }
        return m
    }
}

// MARK: - OBS names

struct SourcesSettingsView: View {
    let store: DeckStore
    @State private var draft = DeckSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextField("Deck scenes start with", text: $draft.scenePrefix)
                TextField("Coding scene", text: $draft.codingScene)
                TextField("Panic / BRB scene", text: $draft.brbScene)
                TextField("Starting Soon scene", text: $draft.startingScene)
                TextField("Ending scene", text: $draft.endingScene)
            } header: {
                Text("Scenes")
            } footer: {
                Text("Go live starts on the Starting Soon scene. A muted mic is fine on Starting Soon, BRB, Ending and the replay scene.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Mic input", text: $draft.micInput)
                TextField("Game audio input", text: $draft.gameAudioInput)
                TextField("Webcam source", text: $draft.webcamSource)
                TextField("Webcam background removal filter", text: $draft.backgroundFilter)
                TextField("Full desktop capture", text: $draft.desktopSource)
                TextField("Avatar overlay", text: $draft.avatarSource)
                TextField("Camera background", text: $draft.cameraBackgroundSource)
                TextField("Game capture", text: $draft.gameCaptureInput)
            } header: {
                Text("Sources")
            }
            Section {
                Toggle("Restart the game capture when it loses its picture", isOn: $draft.captureWatchdog)
                Toggle("Warn when the network drops frames", isOn: $draft.warnNetwork)
                Toggle("Warn when the mic stays muted while live", isOn: $draft.warnMutedMic)
                Toggle("Also show warnings as notifications", isOn: $draft.warningNotifications)
            } header: {
                Text("Warnings")
            } footer: {
                Text(
                    "Warnings show in a strip at the top of the deck until they clear. Notifications are silent and never take focus, but a full-desktop capture shows them on stream."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                TextField("Replay scene", text: $draft.replayScene)
                TextField("Replay media source", text: $draft.replaySource)
                Toggle("Run the replay buffer while live", isOn: $draft.replayWithStream)
            } header: {
                Text("Instant replay")
            } footer: {
                Text("Instant replay saves OBS's replay buffer, plays it in the replay scene, then goes back. Turn the replay buffer on in OBS: Settings → Output → Replay Buffer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Revert") { draft = store.settings }
                Button("Save") {
                    var s = store.settings
                    s.scenePrefix = draft.scenePrefix
                    s.codingScene = draft.codingScene
                    s.brbScene = draft.brbScene
                    s.startingScene = draft.startingScene
                    s.endingScene = draft.endingScene
                    s.gameCaptureInput = draft.gameCaptureInput
                    s.captureWatchdog = draft.captureWatchdog
                    s.warnNetwork = draft.warnNetwork
                    s.warnMutedMic = draft.warnMutedMic
                    s.warningNotifications = draft.warningNotifications
                    s.micInput = draft.micInput
                    s.gameAudioInput = draft.gameAudioInput
                    s.webcamSource = draft.webcamSource
                    s.backgroundFilter = draft.backgroundFilter
                    s.desktopSource = draft.desktopSource
                    s.avatarSource = draft.avatarSource
                    s.cameraBackgroundSource = draft.cameraBackgroundSource
                    s.replayScene = draft.replayScene
                    s.replaySource = draft.replaySource
                    s.replayWithStream = draft.replayWithStream
                    store.updateSettings(s)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            guard !loaded else { return }
            draft = store.settings
            loaded = true
        }
    }
}

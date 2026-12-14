import AppKit
import DeckCore
import DeckUI
import MacSupport
import SwiftUI

@main
struct NeonDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var updates: Updates

    init() {
        // Before AppModel starts the overlay server and hotkeys.
        AppFlavour.takeOver()
        _model = State(initialValue: AppModel())
        _updates = State(initialValue: Updates())
    }

    var body: some Scene {
        Window(AppFlavour.isDev ? "NeonDeck Dev" : "NeonDeck", id: "deck") {
            DeckView(store: model.store, twitch: model.twitch, appIcon: { AppCatalog.icon(bundleID: $0).map(Image.init(nsImage:)) })
                .frame(minWidth: 900, minHeight: 600)
                .background(WindowLevelSetter(floating: model.store.settings.floatOnTop))
        }
        .defaultSize(width: 1240, height: 780)
        .commands {
            UpdateCommands(updates: updates)
            CommandMenu("Deck") {
                Toggle(
                    "Float on Top",
                    isOn: Binding(
                        get: { model.store.settings.floatOnTop },
                        set: { on in
                            var s = model.store.settings
                            s.floatOnTop = on
                            model.store.updateSettings(s)
                        })
                )
                .keyboardShortcut("t", modifiers: [.command, .option])
                Toggle(
                    "Auto-follow Focused App",
                    isOn: Binding(get: { model.store.settings.autoFollow }, set: { _ in model.store.toggleAutoFollow() }))
                Divider()
                Button("Reconnect to OBS") { model.store.reconnect() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView(model: model, updates: updates)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Also needed when run with `swift run`, outside an app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared?.twitch.sessions.flush() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Owns the store and the Mac-only services, and wires them together.
@MainActor
@Observable
final class AppModel {
    /// For the app delegate, to save the stream session on quit.
    @ObservationIgnored static weak var shared: AppModel?
    let store = DeckStore()
    let twitch = TwitchStore()
    @ObservationIgnored let windows = WindowFinder()
    @ObservationIgnored let overlayServer = OverlayServer()
    @ObservationIgnored private var focusWatcher: FocusWatcher?
    @ObservationIgnored private let notifier = WarningNotifier()
    @ObservationIgnored private(set) var hotkeys: HotkeyCenter?
    private(set) var failedHotkeys: [HotkeyAction] = []
    private(set) var overlayClients = 0
    private(set) var overlayServerError: String?

    init() {
        store.endpointResolver = LocalOBSConfig.resolve
        store.windows = windows

        overlayServer.onClientCountChange = { [weak self] count in self?.overlayClients = count }
        do {
            try overlayServer.start()
            store.overlayPublisher = overlayServer
        } catch {
            overlayServerError = "Overlay link unavailable: \(error.localizedDescription)"
        }

        focusWatcher = FocusWatcher { [weak self] bundleID in self?.store.appActivated(bundleID: bundleID) }

        let center = HotkeyCenter { [weak self] action in self?.store.runHotkey(action) }
        hotkeys = center
        store.onHotkeysChanged = { [weak self] bindings in self?.registerHotkeys(bindings) }
        registerHotkeys(store.hotkeys)

        twitch.deck = store
        twitch.playSound = { name in NSSound(named: NSSound.Name(name))?.play() }
        store.onProgramSceneChanged = { [weak self] scene in self?.twitch.programSceneChanged(scene) }
        store.onStreamStateChanged = { [weak self] active in self?.twitch.streamStateChanged(active) }
        store.onTwitchHotkey = { [weak self] action in self?.twitch.runHotkey(action) }
        store.onWarning = { [weak self] warning in
            guard let self, store.settings.warningNotifications else { return }
            notifier.post(warning)
        }
        if store.settings.warningNotifications { notifier.requestPermission() }
        store.isGamingStream = { [weak self] in self?.twitch.isGamingCategory }
        store.extraPreflight = { [weak self] in self?.twitchPreflight() ?? [] }
        twitch.start()

        store.start()
        AppModel.shared = self
    }

    /// The Twitch side of the Go Live check: signed in, title and category.
    private func twitchPreflight() -> [PreflightItem] {
        guard twitch.user != nil else {
            return [PreflightItem(id: "twitch", title: "Twitch", ok: false, detail: "Not signed in: no chat, alerts or credits.")]
        }
        let title = twitch.channel?.title ?? ""
        let category = twitch.channel?.category?.name ?? ""
        return [
            PreflightItem(
                id: "title", title: "Stream title", ok: !title.isEmpty, detail: title.isEmpty ? "No title set." : title),
            PreflightItem(
                id: "category", title: "Category", ok: !category.isEmpty,
                detail: category.isEmpty ? "No category set." : category),
        ]
    }

    func registerHotkeys(_ bindings: [HotkeyBinding]) {
        hotkeys?.register(bindings)
        failedHotkeys = hotkeys?.failed ?? []
    }

    /// Stops global hotkeys while recording a new combo, so pressing an
    /// existing one doesn't fire it.
    func pauseHotkeys(_ paused: Bool) {
        if paused { hotkeys?.unregisterAll() } else { registerHotkeys(store.hotkeys) }
    }
}

/// Applies the float-on-top setting to the deck's window.
struct WindowLevelSetter: NSViewRepresentable {
    let floating: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.level = floating ? .floating : .normal
            window.collectionBehavior = floating ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
            window.setFrameAutosaveName("NeonDeckMain")
        }
    }
}

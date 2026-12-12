import AppKit
import Sparkle
import SwiftUI

/// The stable app (`app.neondeck.mac`) and local dev builds
/// (`app.neondeck.mac.dev`, "NeonDeck Dev") are separate apps. They share
/// settings, and only one runs at a time.
enum AppFlavour {
    static let stableID = "app.neondeck.mac"
    static let devID = "app.neondeck.mac.dev"

    static var isDev: Bool { Bundle.main.bundleIdentifier == devID }

    /// Quits any other copy of NeonDeck (stable or dev) before this one starts,
    /// so the two don't fight over OBS, hotkeys and the overlay link's port.
    @MainActor
    static func takeOver() {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = [stableID, devID]
            .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return }
        others.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(3)
        while others.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
    }
}

/// Sparkle updates from the GitHub releases' appcast. Only release builds
/// carry a feed URL (`SUFeedURL`), so dev builds never update themselves.
@MainActor
@Observable
final class Updates {
    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    private(set) var canCheck = false
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            let can = change.newValue ?? false
            Task { @MainActor in self?.canCheck = can }
        }
    }

    var isAvailable: Bool { controller != nil }

    var automaticallyUpdates: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    func checkForUpdates() { controller?.checkForUpdates(nil) }

    static var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info["CFBundleVersion"] as? String ?? ""
        return build.isEmpty || build == version ? version : "\(version) (\(build))"
    }
}

/// "Check for Updates…" under the app menu's About item.
struct UpdateCommands: Commands {
    let updates: Updates

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if updates.isAvailable {
                Button("Check for Updates…") { updates.checkForUpdates() }
                    .disabled(!updates.canCheck)
            }
        }
    }
}

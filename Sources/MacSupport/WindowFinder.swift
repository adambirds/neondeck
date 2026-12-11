#if os(macOS)
import AppKit
import CoreGraphics
import DeckCore

/// Finds an app's front window using the window server list. Window IDs and
/// owner PIDs need no Screen Recording permission (only titles would).
@MainActor
public final class WindowFinder: WindowProviding {
    /// Skips toolbars, tab strips and popovers.
    private let minimumSize = CGSize(width: 300, height: 200)

    public init() {}

    public func frontWindowID(bundleID: String) -> Int? {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        guard !pids.isEmpty else { return nil }
        // Windows come front to back, so the first match is the app's front window.
        return firstWindow(pids: pids, options: [.optionOnScreenOnly, .excludeDesktopElements])
            ?? firstWindow(pids: pids, options: [.optionAll, .excludeDesktopElements])
    }

    private func firstWindow(pids: Set<pid_t>, options: CGWindowListOption) -> Int? {
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                (w[kCGWindowLayer as String] as? Int) == 0,
                let number = w[kCGWindowNumber as String] as? Int,
                let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                bounds.width >= minimumSize.width, bounds.height >= minimumSize.height
            else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
            return number
        }
        return nil
    }
}

/// Calls back whenever another app comes to the front.
@MainActor
public final class FocusWatcher {
    private var observer: NSObjectProtocol?

    public init(onActivate: @escaping @MainActor (String) -> Void) {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let bundleID = app?.bundleIdentifier else { return }
            MainActor.assumeIsolated { onActivate(bundleID) }
        }
    }

    isolated deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}

/// Apps the user can add to the deck, and their icons.
@MainActor
public enum AppCatalog {
    public struct Entry: Identifiable, Hashable {
        public let bundleID: String
        public let name: String
        public var id: String { bundleID }
    }

    /// Regular apps that are running now, sorted by name.
    public static func runningApps() -> [Entry] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> Entry? in
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return Entry(bundleID: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static var cache: [String: NSImage] = [:]

    public static func icon(bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}
#endif

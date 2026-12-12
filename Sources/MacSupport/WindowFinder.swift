#if os(macOS)
import AppKit
import CoreGraphics
import DeckCore

/// Lists apps' windows using the window server list. Window IDs, owner PIDs
/// and bounds need no permission; titles need Screen Recording.
@MainActor
public final class WindowFinder: WindowProviding {
    /// Skips toolbars, tab strips and popovers.
    private let minimumSize = CGSize(width: 300, height: 200)

    public init() {}

    public func windows(bundleIDs: [String]) -> [String: [AppWindow]] {
        var owners: [pid_t: String] = [:]
        for bundleID in bundleIDs {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                owners[app.processIdentifier] = bundleID
            }
        }
        var result = Dictionary(uniqueKeysWithValues: bundleIDs.map { ($0, [AppWindow]()) })
        guard !owners.isEmpty else { return result }

        let displays = Self.displays()
        let geometry = displays.map { (uuid: $0.uuid, bounds: $0.bounds) }
        let names = Dictionary(displays.map { ($0.uuid, $0.name) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<Int>()
        // On-screen windows come front to back; the full list adds the rest.
        for (options, onScreen) in [
            (CGWindowListOption([.optionOnScreenOnly, .excludeDesktopElements]), true),
            (CGWindowListOption([.optionAll, .excludeDesktopElements]), false),
        ] {
            guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { continue }
            for w in list {
                guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, let bundleID = owners[pid],
                    (w[kCGWindowLayer as String] as? Int) == 0,
                    let number = w[kCGWindowNumber as String] as? Int, !seen.contains(number),
                    let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                    let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                    bounds.width >= minimumSize.width, bounds.height >= minimumSize.height
                else { continue }
                if let alpha = w[kCGWindowAlpha as String] as? Double, alpha <= 0 { continue }
                seen.insert(number)
                let display = WindowChoice.display(for: bounds, in: geometry)
                result[bundleID, default: []].append(
                    AppWindow(
                        id: number, title: w[kCGWindowName as String] as? String, displayUUID: display,
                        screenName: display.flatMap { names[$0] }, width: Int(bounds.width),
                        height: Int(bounds.height), onScreen: onScreen))
            }
        }
        return result
    }

    /// The connected screens, the main one first.
    public static func screens() -> [ScreenInfo] {
        displays().map { ScreenInfo(uuid: $0.uuid, name: $0.name) }
    }

    /// Whether window titles can be read (Screen Recording permission).
    public static var canReadTitles: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks for Screen Recording permission. macOS shows its prompt once;
    /// after that the user turns it on in System Settings.
    public static func requestTitleAccess() {
        if !CGRequestScreenCaptureAccess(),
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(url)
        }
    }

    private static func displays() -> [(uuid: String, bounds: CGRect, name: String)] {
        var screenNames: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                screenNames[id] = screen.localizedName
            }
        }
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).compactMap { id in
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                let string = CFUUIDCreateString(nil, uuid) as String?
            else { return nil }
            return (string, CGDisplayBounds(id), screenNames[id] ?? "Display \(id)")
        }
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

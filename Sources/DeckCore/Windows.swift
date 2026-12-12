import CoreGraphics
import Foundation

/// One of an app's windows, as the Mac's window server reports it.
public struct AppWindow: Sendable, Hashable, Identifiable {
    /// The CGWindowID OBS's window capture needs.
    public var id: Int
    /// The window's title, when NeonDeck has Screen Recording permission.
    public var title: String?
    /// The display holding most of the window (CGDisplay UUID string).
    public var displayUUID: String?
    public var screenName: String?
    public var width: Int
    public var height: Int
    /// False for minimised windows and ones on another Space.
    public var onScreen: Bool

    public init(
        id: Int, title: String? = nil, displayUUID: String? = nil, screenName: String? = nil, width: Int = 0,
        height: Int = 0, onScreen: Bool = true
    ) {
        self.id = id
        self.title = title
        self.displayUUID = displayUUID
        self.screenName = screenName
        self.width = width
        self.height = height
        self.onScreen = onScreen
    }

    /// A readable name for menus: the title, or the size when there is none.
    public var label: String {
        let base = (title?.isEmpty == false ? title : nil) ?? "Window \(width)×\(height)"
        return screenName.map { "\(base) — \($0)" } ?? base
    }
}

/// A connected display.
public struct ScreenInfo: Sendable, Hashable, Identifiable {
    public var uuid: String
    public var name: String
    public var id: String { uuid }

    public init(uuid: String, name: String) {
        self.uuid = uuid
        self.name = name
    }
}

/// Which screen's windows go on stream when NeonDeck picks one by itself.
public enum StreamScreen: Codable, Sendable, Hashable {
    /// The screen the full-desktop capture in OBS shows.
    case desktopCapture
    case display(uuid: String)
    case any
}

/// The rules for which of an app's windows to show.
public enum WindowChoice {
    /// A pinned window wins wherever it is. Otherwise the front visible
    /// window on the stream screen; failing that, only when asked for
    /// explicitly, the front window anywhere.
    ///
    /// - Parameters:
    ///   - windows: the app's windows, visible ones first, front to back.
    ///   - pinned: a window the user pinned, if any.
    ///   - streamDisplay: the stream screen's UUID; nil means any screen.
    ///   - explicit: the user asked for this app now (tile or hotkey), so a
    ///     window on another screen is better than nothing.
    public static func pick(
        from windows: [AppWindow], pinned: Int?, streamDisplay: String?, explicit: Bool
    ) -> AppWindow? {
        if let pinned, let window = windows.first(where: { $0.id == pinned }) { return window }
        let visible = windows.filter(\.onScreen)
        if let match = visible.first(where: { streamDisplay == nil || $0.displayUUID == streamDisplay }) {
            return match
        }
        return explicit ? (visible.first ?? windows.first) : nil
    }

    /// The display a window mostly sits on, given each display's bounds in
    /// global coordinates.
    public static func display(for window: CGRect, in displays: [(uuid: String, bounds: CGRect)]) -> String? {
        var best: (uuid: String, area: CGFloat)?
        for display in displays {
            let overlap = display.bounds.intersection(window)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > 0, area > (best?.area ?? 0) { best = (display.uuid, area) }
        }
        return best?.uuid
    }
}

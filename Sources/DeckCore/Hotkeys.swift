import Foundation

/// Something a global hotkey can do.
public enum HotkeyAction: Codable, Sendable, Hashable, Identifiable {
    /// The nth deck scene (0-based).
    case scene(Int)
    /// The nth capture app (0-based).
    case app(Int)
    case desktop
    case toggleMic
    case panic
    case toggleAutoFollow
    case toggleBackgroundRemoval
    /// Drops a stream marker on Twitch.
    case twitchMarker
    /// Applies the nth Twitch preset (0-based).
    case twitchPreset(Int)
    /// Steps through camera, avatar and off.
    case cycleCamera
    /// Pulls an avatar mood (pressing it again clears it).
    case mood(AvatarMood)
    /// Saves and plays the last moments of the stream.
    case instantReplay

    public var id: String {
        switch self {
        case .scene(let i): return "scene.\(i)"
        case .app(let i): return "app.\(i)"
        case .desktop: return "desktop"
        case .toggleMic: return "mic"
        case .panic: return "panic"
        case .toggleAutoFollow: return "follow"
        case .toggleBackgroundRemoval: return "bgremoval"
        case .twitchMarker: return "twitch.marker"
        case .twitchPreset(let i): return "twitch.preset.\(i)"
        case .cycleCamera: return "camera.cycle"
        case .mood(let mood): return "mood.\(mood.rawValue)"
        case .instantReplay: return "replay"
        }
    }
}

/// A key plus modifiers, using Carbon's key codes and modifier flags so it
/// can be registered as a system-wide hotkey.
public struct KeyCombo: Codable, Sendable, Hashable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    // Carbon modifier flags (HIToolbox Events.h).
    public static let command: UInt32 = 1 << 8
    public static let shift: UInt32 = 1 << 9
    public static let option: UInt32 = 1 << 11
    public static let control: UInt32 = 1 << 12

    /// Needs Control, Option or Command, so typing never fires it.
    public var isUsable: Bool { modifiers & (Self.command | Self.option | Self.control) != 0 }

    public var displayString: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.command != 0 { s += "⌘" }
        return s + (KeyCodes.name(for: keyCode) ?? "#\(keyCode)")
    }
}

public enum KeyCodes {
    static let names: [UInt32: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
        37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
        9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        49: "Space", 36: "↩", 48: "⇥", 123: "←", 124: "→", 125: "↓", 126: "↑",
        27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 42: "\\", 50: "`",
    ]

    /// Key codes for 1...9 then 0, in keyboard order.
    public static let digits: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]

    public static func name(for keyCode: UInt32) -> String? { names[keyCode] }
}

public struct HotkeyBinding: Codable, Sendable, Hashable, Identifiable {
    public var action: HotkeyAction
    public var combo: KeyCombo?

    public var id: String { action.id }

    public init(action: HotkeyAction, combo: KeyCombo?) {
        self.action = action
        self.combo = combo
    }

    /// Defaults: ⌃⌥⌘1–9 for scenes, ⌃⌥1–9 for apps, ⌃⌥0 for the full
    /// desktop, ⌃⌥⌘ M / P / F / B for mic, panic, auto-follow and
    /// background removal, ⌃⌥⌘K for a Twitch stream marker, ⌃⌥⌘C to cycle
    /// camera / avatar / off, and ⌃⌥⌘ H / O / A / S for the avatar's happy,
    /// shocked, angry and smug moods, ⌃⌥⌘R for an instant replay. Twitch
    /// presets start without a combo.
    public static func defaults(sceneCount: Int, appCount: Int, presetCount: Int = 0) -> [HotkeyBinding] {
        let hyper = KeyCombo.control | KeyCombo.option | KeyCombo.command
        let ctrlOpt = KeyCombo.control | KeyCombo.option
        var out: [HotkeyBinding] = []
        for i in 0..<min(sceneCount, 9) {
            out.append(HotkeyBinding(action: .scene(i), combo: KeyCombo(keyCode: KeyCodes.digits[i], modifiers: hyper)))
        }
        for i in 0..<min(appCount, 9) {
            out.append(HotkeyBinding(action: .app(i), combo: KeyCombo(keyCode: KeyCodes.digits[i], modifiers: ctrlOpt)))
        }
        out.append(HotkeyBinding(action: .desktop, combo: KeyCombo(keyCode: 29, modifiers: ctrlOpt)))
        out.append(HotkeyBinding(action: .toggleMic, combo: KeyCombo(keyCode: 46, modifiers: hyper)))
        out.append(HotkeyBinding(action: .panic, combo: KeyCombo(keyCode: 35, modifiers: hyper)))
        out.append(HotkeyBinding(action: .toggleAutoFollow, combo: KeyCombo(keyCode: 3, modifiers: hyper)))
        out.append(HotkeyBinding(action: .toggleBackgroundRemoval, combo: KeyCombo(keyCode: 11, modifiers: hyper)))
        out.append(HotkeyBinding(action: .twitchMarker, combo: KeyCombo(keyCode: 40, modifiers: hyper)))
        out.append(HotkeyBinding(action: .cycleCamera, combo: KeyCombo(keyCode: 8, modifiers: hyper)))  // C
        let moodKeys: [AvatarMood: UInt32] = [.happy: 4, .shocked: 31, .angry: 0, .smug: 1]  // H O A S
        for mood in AvatarMood.allCases {
            out.append(HotkeyBinding(action: .mood(mood), combo: KeyCombo(keyCode: moodKeys[mood]!, modifiers: hyper)))
        }
        out.append(HotkeyBinding(action: .instantReplay, combo: KeyCombo(keyCode: 15, modifiers: hyper)))  // R
        for i in 0..<presetCount { out.append(HotkeyBinding(action: .twitchPreset(i), combo: nil)) }
        return out
    }

    /// Keeps the user's saved combos and adds defaults for actions that are
    /// new (a scene or app added since), without reusing a combo already taken.
    public static func merge(
        saved: [HotkeyBinding], sceneCount: Int, appCount: Int, presetCount: Int = 0
    ) -> [HotkeyBinding] {
        let defaults = defaults(sceneCount: sceneCount, appCount: appCount, presetCount: presetCount)
        let savedByID = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var taken = Set(saved.compactMap(\.combo))
        return defaults.map { binding in
            if let existing = savedByID[binding.id] { return existing }
            var fresh = binding
            if let combo = fresh.combo, taken.contains(combo) { fresh.combo = nil }
            if let combo = fresh.combo { taken.insert(combo) }
            return fresh
        }
    }
}

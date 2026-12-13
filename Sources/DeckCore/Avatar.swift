import Foundation
import TwitchKit

/// What shows in the webcam's spot in every scene.
public enum CameraMode: String, Codable, Sendable, CaseIterable {
    case camera
    case avatar
    case off
}

/// A mood the avatar can pull, from a deck tile, hotkey or Twitch event.
public enum AvatarMood: String, Codable, Sendable, CaseIterable, Identifiable {
    case happy
    case shocked
    case angry
    case smug

    public var id: String { rawValue }
    public var name: String { rawValue.capitalized }

    /// How the avatar reacts to a Twitch alert: big moments shock it.
    public static func reaction(to alert: TwitchAlert) -> AvatarMood {
        switch alert.kind {
        case .raid: return .shocked
        case .giftSub: return alert.amount >= 5 ? .shocked : .happy
        case .cheer: return alert.amount >= 500 ? .shocked : .happy
        case .follow, .sub, .resub: return .happy
        }
    }
}

/// What the avatar overlay page shows, sent as {"type":"avatar","data":{...}}.
public struct AvatarState: Codable, Sendable, Equatable {
    /// Which avatar to draw (robot, penguin or adam in avatars.js).
    public var style: String
    /// Mic level, 0...1 (-60 dB to 0 dB).
    public var level: Double
    public var talking: Bool
    public var shouting: Bool
    public var muted: Bool
    public var sleeping: Bool
    public var expression: String?

    public init(
        style: String = "robot", level: Double = 0, talking: Bool = false, shouting: Bool = false,
        muted: Bool = false, sleeping: Bool = false, expression: String? = nil
    ) {
        self.style = style
        self.level = level
        self.talking = talking
        self.shouting = shouting
        self.muted = muted
        self.sleeping = sleeping
        self.expression = expression
    }
}

/// Turns mic loudness into talking and shouting. Sound has to last a
/// moment (`onset`) before it counts, so clicks and bumps don't move the
/// mouth, and the mouth stays open briefly (`hold`) between syllables.
public struct VoiceDetector: Sendable {
    public var talkDB: Double
    public var shoutDB: Double
    public var onset: TimeInterval
    public var hold: TimeInterval
    private var talkSince: Date?
    private var shoutSince: Date?
    private var lastTalk: Date?
    private var lastShout: Date?

    public init(talkDB: Double = -38, shoutDB: Double = -12, onset: TimeInterval = 0.09, hold: TimeInterval = 0.25) {
        self.talkDB = talkDB
        self.shoutDB = shoutDB
        self.onset = onset
        self.hold = hold
    }

    /// The meter level as 0...1 across -60...0 dB, as `DeckFormat.meterLevel` gives.
    public static func level(forDB db: Double) -> Double { max(0, min(1, (db + 60) / 60)) }

    /// - Parameter level: average (RMS) loudness, 0...1 across -60...0 dB.
    public mutating func update(level: Double, at now: Date) -> (talking: Bool, shouting: Bool) {
        if level >= Self.level(forDB: talkDB) {
            talkSince = talkSince ?? now
            if now.timeIntervalSince(talkSince!) >= onset { lastTalk = now }
        } else {
            talkSince = nil
        }
        if level >= Self.level(forDB: shoutDB) {
            shoutSince = shoutSince ?? now
            if now.timeIntervalSince(shoutSince!) >= onset { lastShout = now }
        } else {
            shoutSince = nil
        }
        let talking = lastTalk.map { now.timeIntervalSince($0) <= hold } ?? false
        // Shouting lingers a little longer so the shout face reads on stream.
        let shouting = lastShout.map { now.timeIntervalSince($0) <= hold * 2 } ?? false
        return (talking || shouting, shouting)
    }
}

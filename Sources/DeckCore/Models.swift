import Foundation
import OBSKit

/// An app whose front window can be shown in the Coding scene.
public struct CaptureApp: Codable, Sendable, Hashable, Identifiable {
    public var bundleID: String
    public var name: String

    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }

    /// The OBS input NeonDeck creates and manages for this app.
    public var inputName: String { "Cap \(name)" }
}

/// What the Coding scene's screen area shows.
public enum ViewTarget: Codable, Sendable, Hashable {
    case desktop
    case app(bundleID: String)
}

/// A rectangle on the 1920x1080 OBS canvas.
public struct CanvasRect: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct DeckSettings: Codable, Sendable, Equatable {
    /// Only scenes whose names start with this appear on the deck.
    public var scenePrefix = "CAGWA | "
    public var codingScene = "CAGWA | Coding"
    public var brbScene = "CAGWA | BRB"
    /// Going live starts on this scene.
    public var startingScene = "CAGWA | Starting Soon"
    public var endingScene = "CAGWA | Ending"
    /// The game capture (capture card) the watchdog and Go Live check watch.
    public var gameCaptureInput = "PS5 Capture"
    /// Restart the game capture when it loses its picture on screen.
    public var captureWatchdog = true
    /// Warn when the network drops frames or is congested.
    public var warnNetwork = true
    /// Warn when the mic stays muted while live (not on quiet scenes).
    public var warnMutedMic = true
    /// Also show warnings as macOS notifications (they never take focus).
    public var warningNotifications = true
    public var micInput = "Mic/Aux"
    public var gameAudioInput = "PS5 Audio"
    public var webcamSource = "Webcam"
    /// The background removal filter on the webcam (obs-backgroundremoval).
    public var backgroundFilter = "Background Removal"
    /// The full-display capture used for "Full desktop".
    public var desktopSource = "Main Display"
    /// Where app window captures sit, inside the Coding overlay's screen frame.
    public var captureFrame = CanvasRect(x: 24, y: 56, width: 1472, height: 796)
    public var apps: [CaptureApp] = [
        CaptureApp(bundleID: "com.microsoft.VSCode", name: "VS Code"),
        CaptureApp(bundleID: "com.googlecode.iterm2", name: "iTerm2"),
        CaptureApp(bundleID: "com.microsoft.edgemac", name: "Edge"),
    ]
    /// Follow the focused app: switching to a listed app changes the capture.
    public var autoFollow = false
    /// Picking an app on the deck also switches to the Coding scene.
    public var appButtonsSwitchScene = true
    public var floatOnTop = false
    /// Where app windows are taken from unless one is pinned.
    public var streamScreen = StreamScreen.desktopCapture
    /// The avatar overlay (avatar.html), placed over the webcam in each scene.
    public var avatarSource = "Avatar"
    /// The neon background behind the webcam and avatar (cam-bg.html).
    public var cameraBackgroundSource = "OVL Cam BG"
    /// The scene that plays instant replays (no deck prefix, so no tile).
    public var replayScene = "Instant Replay"
    /// The media source in it that plays the saved replay file.
    public var replaySource = "Replay"
    /// Run OBS's replay buffer whenever the stream is live.
    public var replayWithStream = true
    /// Which avatar avatar.html draws.
    public var avatarStyle = "robot"
    /// Louder than this (dBFS) counts as talking, and this as shouting.
    public var avatarTalkDB = -38.0
    public var avatarShoutDB = -12.0
    /// How long a mood stays on; 0 keeps it until cleared.
    public var moodSeconds = 6.0
    /// Fall asleep while the BRB scene is live.
    public var avatarSleepsOnBRB = true
    /// Look happy for a moment when someone follows on Twitch.
    public var avatarHappyOnFollow = true

    public init() {}

    public func displayName(forScene scene: String) -> String {
        scene.hasPrefix(scenePrefix) ? String(scene.dropFirst(scenePrefix.count)) : scene
    }

    /// Scenes where a muted mic is expected.
    public var quietScenes: Set<String> { [startingScene, brbScene, endingScene, replayScene] }

    /// Capture inputs NeonDeck shows and hides in the Coding scene.
    public var captureSources: [String] { [desktopSource] + apps.map(\.inputName) }

    public func source(for target: ViewTarget) -> String? {
        switch target {
        case .desktop: return desktopSource
        case .app(let bundleID): return apps.first { $0.bundleID == bundleID }?.inputName
        }
    }

    public func target(forSource source: String) -> ViewTarget? {
        if source == desktopSource { return .desktop }
        return apps.first { $0.inputName == source }.map { .app(bundleID: $0.bundleID) }
    }

    // Decode field by field so settings saved by an older build keep working.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DeckSettings()
        scenePrefix = try c.decodeIfPresent(String.self, forKey: .scenePrefix) ?? d.scenePrefix
        codingScene = try c.decodeIfPresent(String.self, forKey: .codingScene) ?? d.codingScene
        brbScene = try c.decodeIfPresent(String.self, forKey: .brbScene) ?? d.brbScene
        startingScene = try c.decodeIfPresent(String.self, forKey: .startingScene) ?? d.startingScene
        endingScene = try c.decodeIfPresent(String.self, forKey: .endingScene) ?? d.endingScene
        gameCaptureInput = try c.decodeIfPresent(String.self, forKey: .gameCaptureInput) ?? d.gameCaptureInput
        captureWatchdog = try c.decodeIfPresent(Bool.self, forKey: .captureWatchdog) ?? d.captureWatchdog
        warnNetwork = try c.decodeIfPresent(Bool.self, forKey: .warnNetwork) ?? d.warnNetwork
        warnMutedMic = try c.decodeIfPresent(Bool.self, forKey: .warnMutedMic) ?? d.warnMutedMic
        warningNotifications =
            try c.decodeIfPresent(Bool.self, forKey: .warningNotifications) ?? d.warningNotifications
        micInput = try c.decodeIfPresent(String.self, forKey: .micInput) ?? d.micInput
        gameAudioInput = try c.decodeIfPresent(String.self, forKey: .gameAudioInput) ?? d.gameAudioInput
        webcamSource = try c.decodeIfPresent(String.self, forKey: .webcamSource) ?? d.webcamSource
        backgroundFilter = try c.decodeIfPresent(String.self, forKey: .backgroundFilter) ?? d.backgroundFilter
        desktopSource = try c.decodeIfPresent(String.self, forKey: .desktopSource) ?? d.desktopSource
        captureFrame = try c.decodeIfPresent(CanvasRect.self, forKey: .captureFrame) ?? d.captureFrame
        apps = try c.decodeIfPresent([CaptureApp].self, forKey: .apps) ?? d.apps
        autoFollow = try c.decodeIfPresent(Bool.self, forKey: .autoFollow) ?? d.autoFollow
        appButtonsSwitchScene =
            try c.decodeIfPresent(Bool.self, forKey: .appButtonsSwitchScene) ?? d.appButtonsSwitchScene
        floatOnTop = try c.decodeIfPresent(Bool.self, forKey: .floatOnTop) ?? d.floatOnTop
        streamScreen = try c.decodeIfPresent(StreamScreen.self, forKey: .streamScreen) ?? d.streamScreen
        avatarSource = try c.decodeIfPresent(String.self, forKey: .avatarSource) ?? d.avatarSource
        cameraBackgroundSource =
            try c.decodeIfPresent(String.self, forKey: .cameraBackgroundSource) ?? d.cameraBackgroundSource
        avatarStyle = try c.decodeIfPresent(String.self, forKey: .avatarStyle) ?? d.avatarStyle
        avatarTalkDB = try c.decodeIfPresent(Double.self, forKey: .avatarTalkDB) ?? d.avatarTalkDB
        avatarShoutDB = try c.decodeIfPresent(Double.self, forKey: .avatarShoutDB) ?? d.avatarShoutDB
        moodSeconds = try c.decodeIfPresent(Double.self, forKey: .moodSeconds) ?? d.moodSeconds
        avatarSleepsOnBRB = try c.decodeIfPresent(Bool.self, forKey: .avatarSleepsOnBRB) ?? d.avatarSleepsOnBRB
        avatarHappyOnFollow = try c.decodeIfPresent(Bool.self, forKey: .avatarHappyOnFollow) ?? d.avatarHappyOnFollow
        replayScene = try c.decodeIfPresent(String.self, forKey: .replayScene) ?? d.replayScene
        replaySource = try c.decodeIfPresent(String.self, forKey: .replaySource) ?? d.replaySource
        replayWithStream = try c.decodeIfPresent(Bool.self, forKey: .replayWithStream) ?? d.replayWithStream
    }
}

/// The live text the overlays show. Field names match the overlays' config.js.
public struct OverlayState: Codable, Sendable, Equatable {
    public var topic = "Code, games & good vibes"
    public var nowBuilding = "Something awesome"
    public var nowPlaying = ""
    public var nextStream = ""
    public var ticker = [
        "Welcome in! Grab a drink and say hi in chat",
        "Enjoying the stream? Hit follow so you never miss one",
        "Coding & gaming, live on Twitch",
        "Questions about the code? Drop them in chat",
        "twitch.tv/codingandgamingwithadam",
    ]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OverlayState()
        topic = try c.decodeIfPresent(String.self, forKey: .topic) ?? d.topic
        nowBuilding = try c.decodeIfPresent(String.self, forKey: .nowBuilding) ?? d.nowBuilding
        nowPlaying = try c.decodeIfPresent(String.self, forKey: .nowPlaying) ?? d.nowPlaying
        nextStream = try c.decodeIfPresent(String.self, forKey: .nextStream) ?? d.nextStream
        ticker = try c.decodeIfPresent([String].self, forKey: .ticker) ?? d.ticker
    }

    /// The ticker without blank lines, as the overlays should show it.
    public var cleaned: OverlayState {
        var copy = self
        copy.ticker = ticker.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return copy
    }
}

/// How the stream is doing: bitrate, drops and how hard the Mac is working.
public struct StreamHealth: Sendable, Equatable {
    /// Upload bitrate in kbps, from the bytes sent since the last poll.
    public var bitrateKbps = 0.0
    /// The last two minutes of bitrate, oldest first.
    public var bitrateHistory: [Double] = []
    public var cpuPercent = 0.0
    public var memoryMB = 0.0
    public var fps = 0.0
    /// Average time to render a frame, in milliseconds.
    public var renderMs = 0.0
    /// Frames OBS couldn't render in time (GPU or scene too heavy), since the last poll.
    public var renderLagPercent = 0.0
    /// Frames the encoder skipped (encoder overloaded), since the last poll.
    public var encoderLagPercent = 0.0
    public var diskGB = 0.0

    public init() {}

    public static let historyLength = 120

    public enum Level: Sendable { case good, warning, bad }

    /// Worst of the checks, for the header chip.
    public func level(stream: OutputStatus) -> Level {
        // Bitrate counts once there are a few readings: it starts at 0.
        let lowBitrate = bitrateHistory.count >= 5 && bitrateKbps < 500
        if stream.active && (stream.droppedPercent >= 5 || stream.congestion >= 0.5 || lowBitrate) { return .bad }
        if stream.droppedPercent >= 1 || stream.congestion >= 0.2 || renderLagPercent >= 2 || encoderLagPercent >= 2
            || cpuPercent >= 85
        {
            return .warning
        }
        return .good
    }
}

/// Status of the stream or recording output.
public struct OutputStatus: Sendable, Equatable {
    public var active = false
    public var timecode = "00:00:00"
    public var skippedFrames = 0
    public var totalFrames = 0
    public var congestion = 0.0
    public var bytes = 0

    public init() {}

    public init(
        active: Bool, timecode: String, skippedFrames: Int = 0, totalFrames: Int = 0, congestion: Double = 0,
        bytes: Int = 0
    ) {
        self.bytes = bytes
        self.active = active
        self.timecode = timecode
        self.skippedFrames = skippedFrames
        self.totalFrames = totalFrames
        self.congestion = congestion
    }

    /// Percentage of frames dropped, for the warning badge.
    public var droppedPercent: Double {
        totalFrames > 0 ? Double(skippedFrames) / Double(totalFrames) * 100 : 0
    }
}

/// Commands relayed between NeonDeck instances through OBS's CustomEvent,
/// so a deck without window access (an iPad) can ask the Mac to act.
public enum DeckCommand: Codable, Sendable, Equatable {
    case switchView(ViewTarget, switchScene: Bool)
    case setOverlay(OverlayState)
}

public struct DeckEnvelope: Codable, Sendable, Equatable {
    public static let marker = "neondeck/1"

    public var app: String
    public var sender: String
    public var command: DeckCommand

    public init(sender: String, command: DeckCommand) {
        self.app = Self.marker
        self.sender = sender
        self.command = command
    }

    /// Reads a CustomEvent payload; nil when it isn't a NeonDeck message.
    public static func decode(_ eventData: JSON) -> DeckEnvelope? {
        guard eventData["app"]?.string == marker else { return nil }
        return try? eventData.decode(as: DeckEnvelope.self)
    }
}

public struct DeckNotice: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public let text: String
    public let isError: Bool

    public init(_ text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

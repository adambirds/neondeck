import Foundation

/// Something wrong right now that the deck keeps showing until it clears.
public struct DeckWarning: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable { case network, micMuted, capture }

    public let kind: Kind
    public let title: String
    public let detail: String

    public var id: String { kind.rawValue }

    public init(_ kind: Kind, title: String, detail: String) {
        self.kind = kind
        self.title = title
        self.detail = detail
    }
}

/// Watches the stream output for dropped frames and congestion over the
/// last 30 seconds, so a blip doesn't warn but a struggling network does.
struct NetworkWatch {
    struct Sample {
        var at: Date
        var skipped: Int
        var total: Int
        var congestion: Double
    }

    static let window: TimeInterval = 30
    /// Warn at this share of frames dropped (percent) or average congestion.
    static let droppedLimit = 2.0
    static let congestionLimit = 0.4

    private(set) var samples: [Sample] = []

    mutating func add(_ stream: OutputStatus, at now: Date) {
        guard stream.active else {
            samples = []
            return
        }
        // OBS restarted the output (a reconnect): counters went back to 0.
        if let last = samples.last, stream.totalFrames < last.total { samples = [] }
        samples.append(Sample(at: now, skipped: stream.skippedFrames, total: stream.totalFrames, congestion: stream.congestion))
        samples.removeAll { now.timeIntervalSince($0.at) > Self.window }
    }

    /// Dropped frames (percent) and average congestion across the window,
    /// once it holds at least 15 seconds.
    var summary: (dropped: Double, congestion: Double)? {
        guard let first = samples.first, let last = samples.last, last.at.timeIntervalSince(first.at) >= 15 else {
            return nil
        }
        let frames = last.total - first.total
        let dropped = frames > 0 ? Double(max(last.skipped - first.skipped, 0)) / Double(frames) * 100 : 0
        let congestion = samples.map(\.congestion).reduce(0, +) / Double(samples.count)
        return (dropped, congestion)
    }

    /// A warning while the network is struggling; suggests a bitrate about a
    /// quarter lower than the current one.
    func warning(bitrateKbps: Double) -> DeckWarning? {
        guard let s = summary, s.dropped >= Self.droppedLimit || s.congestion >= Self.congestionLimit else { return nil }
        let problem =
            s.dropped >= Self.droppedLimit
            ? String(format: "%.0f%% of frames dropped in the last 30 s.", s.dropped)
            : String(format: "Congestion around %.0f%% for the last 30 s.", s.congestion * 100)
        var detail = problem
        if bitrateKbps >= 1500 {
            let suggested = max(1000, Int(bitrateKbps * 0.75 / 500) * 500)
            detail += " Try about \(suggested) kbps in OBS → Settings → Output."
        }
        return DeckWarning(.network, title: "Network struggling", detail: detail)
    }
}

/// Watches a capture source's picture and decides when to restart it.
struct CaptureWatch {
    enum Action: Equatable {
        case none
        /// Restart the device (re-select it in OBS).
        case restart
        /// Restarting didn't help: tell the user.
        case giveUp
        /// The picture came back after a restart or a warning.
        case recovered
        /// It went off screen while down: drop the warning quietly.
        case stopped
    }

    /// Checks without a picture before acting (checks run every 2 seconds).
    static let missesBeforeRestart = 3
    static let maxRestarts = 2
    /// Time a restart gets to bring the picture back.
    static let restartGrace: TimeInterval = 8

    private(set) var misses = 0
    private(set) var restarts = 0
    private(set) var gaveUp = false
    private var lastRestart: Date?

    /// Feeds one check; `hasPicture` is nil when it isn't being watched now.
    mutating func check(hasPicture: Bool?, at now: Date) -> Action {
        guard let hasPicture else {
            let wasDown = restarts > 0 || gaveUp
            self = CaptureWatch()
            return wasDown ? .stopped : .none
        }
        if hasPicture {
            let wasDown = restarts > 0 || gaveUp
            misses = 0
            restarts = 0
            gaveUp = false
            lastRestart = nil
            return wasDown ? .recovered : .none
        }
        misses += 1
        guard misses >= Self.missesBeforeRestart, !gaveUp else { return .none }
        if let last = lastRestart, now.timeIntervalSince(last) < Self.restartGrace { return .none }
        if restarts >= Self.maxRestarts {
            gaveUp = true
            return .giveUp
        }
        restarts += 1
        lastRestart = now
        return .restart
    }
}

/// Notices the mic staying muted while live on a scene where you talk.
struct MutedMicWatch {
    static let grace: TimeInterval = 30

    private(set) var mutedSince: Date?

    mutating func update(live: Bool, muted: Bool, quietScene: Bool, at now: Date) -> Bool {
        guard live, muted, !quietScene else {
            mutedSince = nil
            return false
        }
        if mutedSince == nil { mutedSince = now }
        return now.timeIntervalSince(mutedSince!) >= Self.grace
    }
}

/// One line of the Go Live check.
public struct PreflightItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let ok: Bool
    public let detail: String

    public init(id: String, title: String, ok: Bool, detail: String = "") {
        self.id = id
        self.title = title
        self.ok = ok
        self.detail = detail
    }
}

/// The checks before going live, shown when something needs a look.
public struct PreflightReport: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public let items: [PreflightItem]

    public init(items: [PreflightItem]) { self.items = items }

    public var problems: [PreflightItem] { items.filter { !$0.ok } }
}

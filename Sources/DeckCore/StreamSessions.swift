import Foundation
import Observation
import TwitchKit

/// One stream, from going live to going offline: who followed, subbed,
/// cheered and raided, who chatted, and how many watched. Saved to disk as
/// it happens, so a NeonDeck restart mid-stream carries on with the same one.
public struct StreamSession: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Twitch's stream ID, once Twitch reports the channel live.
    public var twitchStreamID: String?
    public var startedAt: Date
    public var endedAt: Date?
    public var title: String
    public var category: String
    public var alerts: [TwitchAlert] = []
    /// Messages per chatter, keyed by display name.
    public var chatMessages: [String: Int] = [:]
    public var peakViewers = 0
    /// Viewer counts sampled every 30 seconds, for the average.
    public var viewerSamples: [Int] = []
    public var followersAtStart: Int?
    public var followersAtEnd: Int?
    public var clips: [URL] = []
    public var markers = 0
    /// When Twitch or OBS last said this stream was live: its end, if
    /// NeonDeck wasn't running when it actually ended.
    public var lastSeenLive: Date?

    public init(id: String = UUID().uuidString, startedAt: Date = Date(), title: String = "", category: String = "") {
        self.id = id
        self.startedAt = startedAt
        self.title = title
        self.category = category
    }

    public var isLive: Bool { endedAt == nil }

    public var duration: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }

    public var averageViewers: Int {
        viewerSamples.isEmpty ? 0 : Int((Double(viewerSamples.reduce(0, +)) / Double(viewerSamples.count)).rounded())
    }

    public func alerts(_ kinds: TwitchAlert.Kind...) -> [TwitchAlert] { alerts.filter { kinds.contains($0.kind) } }

    public var newFollowers: [String] { unique(alerts(.follow).map(\.user)) }
    public var subscribers: [String] { unique(alerts(.sub, .resub).map(\.user)) }
    /// Gifters with how many subs they gave.
    public var gifters: [(name: String, count: Int)] { totals(alerts(.giftSub)) }
    /// Cheerers with their total bits.
    public var cheerers: [(name: String, bits: Int)] { totals(alerts(.cheer)).map { ($0.name, $0.count) } }
    public var raiders: [(name: String, viewers: Int)] { alerts(.raid).map { ($0.user, $0.amount) } }
    public var totalBits: Int { alerts(.cheer).map(\.amount).reduce(0, +) }
    public var giftedSubs: Int { alerts(.giftSub).map(\.amount).reduce(0, +) }
    public var messageCount: Int { chatMessages.values.reduce(0, +) }

    /// Most messages first.
    public var topChatters: [(name: String, messages: Int)] {
        chatMessages.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0.lowercased()).inserted }
    }

    private func totals(_ list: [TwitchAlert]) -> [(name: String, count: Int)] {
        var order: [String] = []
        var sums: [String: Int] = [:]
        for a in list {
            if sums[a.user] == nil { order.append(a.user) }
            sums[a.user, default: 0] += a.amount
        }
        return order.map { ($0, sums[$0]!) }.sorted { $0.count > $1.count }
    }

    /// A recap to paste into Discord.
    public var recapText: String {
        var lines = ["**Stream recap: \(title.isEmpty ? "CAGWA" : title)**"]
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        lines.append("\(f.string(from: startedAt)) · \(DeckFormat.duration(duration))\(category.isEmpty ? "" : " · \(category)")")
        lines.append("Peak \(peakViewers) viewers, \(averageViewers) on average · \(messageCount) chat messages")
        if !newFollowers.isEmpty { lines.append("New followers (\(newFollowers.count)): \(newFollowers.joined(separator: ", "))") }
        if !subscribers.isEmpty { lines.append("Subs: \(subscribers.joined(separator: ", "))") }
        if !gifters.isEmpty {
            lines.append("Gifted subs: " + gifters.map { "\($0.name) (\($0.count))" }.joined(separator: ", "))
        }
        if !cheerers.isEmpty { lines.append("Bits: " + cheerers.map { "\($0.name) (\($0.bits))" }.joined(separator: ", ")) }
        if !raiders.isEmpty { lines.append("Raids: " + raiders.map { "\($0.name) (\($0.viewers))" }.joined(separator: ", ")) }
        let top = topChatters.prefix(5)
        if !top.isEmpty { lines.append("Top chatters: " + top.map { "\($0.name) (\($0.messages))" }.joined(separator: ", ")) }
        if !clips.isEmpty { lines.append("Clips: " + clips.map(\.absoluteString).joined(separator: " ")) }
        lines.append("Thanks for hanging out!")
        return lines.joined(separator: "\n")
    }

    /// What the Ending scene's rolling credits show.
    public var credits: StreamCredits {
        StreamCredits(
            followers: newFollowers, subscribers: subscribers,
            gifters: gifters.map { "\($0.name) × \($0.count)" },
            cheerers: cheerers.map { "\($0.name) · \($0.bits) bits" },
            raiders: raiders.map { "\($0.name) · \($0.viewers)" },
            chatters: topChatters.prefix(30).map(\.name),
            stats: [
                "\(peakViewers) peak viewers", "\(messageCount) messages",
                "\(newFollowers.count) new follower\(newFollowers.count == 1 ? "" : "s")",
            ])
    }
}

/// The rolling credits on the Ending scene, sent as {"type":"credits","data":{...}}.
public struct StreamCredits: Codable, Sendable, Equatable {
    public var followers: [String]
    public var subscribers: [String]
    public var gifters: [String]
    public var cheerers: [String]
    public var raiders: [String]
    public var chatters: [String]
    public var stats: [String]
}

/// Keeps the live stream's session and the history of past streams, as JSON
/// files in Application Support/NeonDeck/Streams (shared by NeonDeck and
/// NeonDeck Dev).
@MainActor
@Observable
public final class StreamSessionStore {
    public private(set) var current: StreamSession?
    /// Finished streams, newest first.
    public private(set) var history: [StreamSession] = []
    /// A stream that just ended, to show its recap once.
    public var justEnded: StreamSession?

    /// Called whenever the current session's credits change.
    @ObservationIgnored public var onCreditsChanged: ((StreamCredits) -> Void)?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// Polls in a row that found the channel offline.
    @ObservationIgnored private var offlinePolls = 0

    public init(folder: URL? = nil) {
        self.folder =
            folder
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NeonDeck/Streams", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let sessions = files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(StreamSession.self, from: Data(contentsOf: $0)) }
        current = sessions.filter(\.isLive).max { $0.startedAt < $1.startedAt }
        history = sessions.filter { !$0.isLive }.sorted { $0.startedAt > $1.startedAt }
        // Any other unfinished one was left by a crash: close it off.
        for var stale in sessions where stale.isLive && stale.id != current?.id {
            stale.endedAt = stale.lastSeenLive ?? stale.startedAt
            write(stale)
            history.append(stale)
        }
        history.sort { $0.startedAt > $1.startedAt }
    }

    // MARK: - Lifecycle

    /// Twitch's view of the channel, every 30 seconds. Starts, adopts,
    /// resumes or ends the session to match.
    public func twitchPolled(live: LiveStream?, followers: Int?, channel: ChannelInfo?, now: Date = Date()) {
        guard let live else {
            offlinePolls += 1
            // Two offline polls in a row (Twitch can blip) end the stream.
            if offlinePolls >= 2, current != nil { endAtLastSeen(now: now, followers: followers) }
            return
        }
        offlinePolls = 0
        // A different stream than the one saved: that one is over.
        if let id = current?.twitchStreamID, id != live.id { endAtLastSeen(now: now, followers: nil) }
        if current == nil { begin(at: live.startedAt, followers: followers) }
        update { s in
            s.twitchStreamID = live.id
            s.lastSeenLive = now
            s.startedAt = min(s.startedAt, live.startedAt)
            s.peakViewers = max(s.peakViewers, live.viewers)
            s.viewerSamples.append(live.viewers)
            if let channel {
                s.title = channel.title
                s.category = channel.category?.name ?? s.category
            }
            if s.followersAtStart == nil { s.followersAtStart = followers }
            s.followersAtEnd = followers
        }
    }

    /// OBS started streaming: open a session before Twitch reports live.
    public func obsStreamStarted(now: Date = Date()) {
        offlinePolls = 0
        if current == nil { begin(at: now, followers: nil) }
        update { $0.lastSeenLive = now }
    }

    /// OBS stopped streaming. Without Twitch to confirm, that's the end.
    public func obsStreamStopped(twitchConnected: Bool, now: Date = Date()) {
        if !twitchConnected { end(now: now) }
    }

    private func begin(at date: Date, followers: Int?) {
        var s = StreamSession(startedAt: date)
        s.followersAtStart = followers
        current = s
        save(now: true)
    }

    public func end(now: Date = Date(), followers: Int? = nil) {
        guard var s = current else { return }
        s.endedAt = max(now, s.startedAt)
        if let followers { s.followersAtEnd = followers }
        write(s)
        current = nil
        history.insert(s, at: 0)
        justEnded = s
    }

    /// Twitch says the stream is over: it ended when last seen live (give or
    /// take a poll), which may be long ago if NeonDeck was closed at the time.
    private func endAtLastSeen(now: Date, followers: Int?) {
        let seen = current?.lastSeenLive ?? now
        end(now: min(now, seen.addingTimeInterval(30)), followers: followers)
        // One that ended long before NeonDeck noticed (it wasn't running)
        // goes to History without popping up its recap.
        if now.timeIntervalSince(seen) >= 3600 { justEnded = nil }
    }

    // MARK: - Recording

    public func record(_ alert: TwitchAlert) { update { $0.alerts.append(alert) } }

    public func recordChat(from name: String) { update { $0.chatMessages[name, default: 0] += 1 } }

    public func recordClip(_ url: URL) { update { $0.clips.append(url) } }

    public func recordMarker() { update { $0.markers += 1 } }

    public func delete(_ session: StreamSession) {
        history.removeAll { $0.id == session.id }
        try? FileManager.default.removeItem(at: file(for: session))
    }

    private func update(_ change: (inout StreamSession) -> Void) {
        guard var s = current else { return }
        let before = s.credits
        change(&s)
        current = s
        if s.credits != before { onCreditsChanged?(s.credits) }
        save()
    }

    // MARK: - Saving

    /// Writes the current session, at most every couple of seconds.
    private func save(now: Bool = false) {
        if now {
            if let current { write(current) }
            return
        }
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.saveTask = nil
            if let current = self.current { self.write(current) }
        }
    }

    /// Saves straight away (on quit).
    public func flush() {
        saveTask?.cancel()
        saveTask = nil
        if let current { write(current) }
    }

    private func file(for s: StreamSession) -> URL { folder.appendingPathComponent("\(s.id).json") }

    private func write(_ s: StreamSession) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(s) { try? data.write(to: file(for: s), options: .atomic) }
    }
}

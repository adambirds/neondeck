import Foundation

public struct TwitchUser: Codable, Sendable, Hashable {
    public var id: String
    public var login: String
    public var displayName: String

    public init(id: String, login: String, displayName: String) {
        self.id = id
        self.login = login
        self.displayName = displayName
    }
}

/// A Twitch category (a game, or one like "Software and Game Development").
public struct TwitchCategory: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var boxArtURL: String?

    public init(id: String, name: String, boxArtURL: String? = nil) {
        self.id = id
        self.name = name
        self.boxArtURL = boxArtURL
    }
}

/// The channel details viewers see: title, category, tags and content labels.
public struct ChannelInfo: Codable, Sendable, Equatable {
    public var title: String
    public var category: TwitchCategory?
    public var tags: [String]
    /// IDs of the content classification labels that are on.
    public var labels: Set<String>

    public init(title: String = "", category: TwitchCategory? = nil, tags: [String] = [], labels: Set<String> = []) {
        self.title = title
        self.category = category
        self.tags = tags
        self.labels = labels
    }

    /// Twitch's limits.
    public static let maxTitleLength = 140
    public static let maxTags = 10
}

/// Content classification labels a broadcaster can set. ("Mature-rated
/// game" is set by Twitch from the category, so it isn't here.)
public enum ContentLabel: String, CaseIterable, Sendable, Identifiable {
    case politics = "DebatedSocialIssuesAndPolitics"
    case drugs = "DrugsIntoxication"
    case sexualThemes = "SexualThemes"
    case violence = "ViolentGraphic"
    case gambling = "Gambling"
    case profanity = "ProfanityVulgarity"

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .politics: return "Politics and sensitive social issues"
        case .drugs: return "Drugs, intoxication or excessive tobacco use"
        case .sexualThemes: return "Sexual themes"
        case .violence: return "Significant violence"
        case .gambling: return "Gambling"
        case .profanity: return "Significant profanity or vulgarity"
        }
    }
}

public enum TwitchTags {
    public static let maxLength = 25

    /// Twitch tags are letters and digits only, up to 25 characters. Returns
    /// the tag with spaces and symbols removed, or nil if nothing is left.
    public static func clean(_ raw: String) -> String? {
        let kept = String(raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
        let tag = String(kept.prefix(maxLength))
        return tag.isEmpty ? nil : tag
    }

    /// Splits typed text on commas and spaces into clean tags.
    public static func parse(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { clean(String($0)) }
    }
}

/// A creator goal (followers, subs and so on). Goals are read-only through
/// the API: they're created and edited in the Twitch dashboard.
public struct TwitchGoal: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var type: String
    public var description: String
    public var current: Int
    public var target: Int

    public init(id: String, type: String, description: String, current: Int, target: Int) {
        self.id = id
        self.type = type
        self.description = description
        self.current = current
        self.target = target
    }

    public var progress: Double { target > 0 ? min(Double(current) / Double(target), 1) : 0 }

    public var typeName: String {
        switch type {
        case "follower": return "Followers"
        case "subscription": return "Sub points"
        case "subscription_count": return "Subs"
        case "new_subscription": return "New sub points"
        case "new_subscription_count": return "New subs"
        case "new_bit": return "Bits"
        case "new_cheerer": return "New cheerers"
        default: return type.capitalized
        }
    }
}

public struct TwitchTokens: Codable, Sendable, Equatable {
    public var access: String
    public var refresh: String

    public init(access: String, refresh: String) {
        self.access = access
        self.refresh = refresh
    }
}

/// What the user needs to finish signing in on twitch.tv/activate.
public struct DeviceCode: Sendable, Equatable {
    public var deviceCode: String
    public var userCode: String
    public var verificationURL: URL
    /// Seconds between token polls.
    public var interval: Int
    public var expiresAt: Date

    public init(deviceCode: String, userCode: String, verificationURL: URL, interval: Int, expiresAt: Date) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.verificationURL = verificationURL
        self.interval = interval
        self.expiresAt = expiresAt
    }
}

public struct CommercialResult: Sendable, Equatable {
    public var length: Int
    /// Seconds before another ad can run.
    public var retryAfter: Int
}

public enum TwitchError: Error, LocalizedError, Equatable {
    case noClientID
    case notSignedIn
    case authorizationPending
    case slowDown
    case signInExpired
    case userNotFound(String)
    case http(status: Int, message: String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .noClientID: return "Add your Twitch Client ID in Settings → Twitch"
        case .notSignedIn: return "Sign in to Twitch first"
        case .authorizationPending: return "Waiting for you to approve the sign-in"
        case .slowDown: return "Twitch asked to slow down"
        case .signInExpired: return "The sign-in code expired. Try again."
        case .userNotFound(let login): return "No Twitch user called \(login)"
        case .http(let status, let message): return "Twitch: \(message.isEmpty ? "error \(status)" : message)"
        case .badResponse: return "Twitch sent a response NeonDeck didn't understand"
        }
    }
}

/// Everything NeonDeck asks permission for when signing in.
public enum TwitchScopes {
    public static let all = [
        "channel:manage:broadcast",  // title, category, tags, labels, markers
        "clips:edit",
        "channel:edit:commercial",
        "channel:manage:raids",
        "moderator:manage:shoutouts",
        "moderator:manage:announcements",
        "moderator:read:followers",
        "channel:read:goals",
        "user:read:chat",  // chat in the deck (EventSub)
        "user:write:chat",
        "moderator:read:chatters",
        "channel:read:subscriptions",  // alerts
        "bits:read",
        "moderator:manage:chat_messages",  // mod tools
        "moderator:manage:banned_users",
        "channel:read:hype_train",
        "channel:read:redemptions",  // channel points (later)
        "channel:manage:redemptions",
    ]
}

/// One chat message, from EventSub's channel.chat.message.
public struct ChatMessage: Sendable, Hashable, Identifiable {
    public enum Part: Sendable, Hashable {
        case text(String)
        /// An emote: its name and Twitch's emote ID (for the image).
        case emote(name: String, id: String)
        case mention(String)
    }

    public var id: String
    public var userID: String
    public var login: String
    public var displayName: String
    /// The chatter's name colour, like "#FF4500", or nil if they never set one.
    public var color: String?
    /// Badge set IDs: broadcaster, moderator, vip, subscriber and so on.
    public var badges: [String]
    public var parts: [Part]
    public var date: Date

    public init(
        id: String, userID: String, login: String, displayName: String, color: String? = nil, badges: [String] = [],
        parts: [Part], date: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.login = login
        self.displayName = displayName
        self.color = color
        self.badges = badges
        self.parts = parts
        self.date = date
    }

    public var text: String {
        parts.map {
            switch $0 {
            case .text(let t): return t
            case .emote(let name, _): return name
            case .mention(let m): return m
            }
        }.joined()
    }

    public static func emoteURL(_ id: String) -> URL? {
        URL(string: "https://static-cdn.jtvnw.net/emoticons/v2/\(id)/default/dark/1.0")
    }
}

/// Something worth an on-stream alert.
public struct TwitchAlert: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case follow, sub, resub, giftSub, cheer, raid

        public var title: String {
            switch self {
            case .follow: return "New follower"
            case .sub: return "New subscriber"
            case .resub: return "Resub"
            case .giftSub: return "Gifted subs"
            case .cheer: return "Cheer"
            case .raid: return "Raid"
            }
        }
    }

    public var id: String
    public var kind: Kind
    /// Who did it ("Anonymous" for anonymous gifts and cheers).
    public var user: String
    /// Bits, gifted subs, raiders, or months for a resub. 0 when it doesn't apply.
    public var amount: Int
    /// "1000", "2000", "3000" for subs; empty otherwise.
    public var tier: String
    /// The viewer's message (cheers and resubs), if any.
    public var message: String
    public var date: Date

    public init(
        id: String = UUID().uuidString, kind: Kind, user: String, amount: Int = 0, tier: String = "",
        message: String = "", date: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.user = user
        self.amount = amount
        self.tier = tier
        self.message = message
        self.date = date
    }

    /// One line describing it, for the deck's chat feed.
    public var summary: String {
        let tierName = tier == "2000" ? " (tier 2)" : tier == "3000" ? " (tier 3)" : ""
        switch kind {
        case .follow: return "\(user) followed"
        case .sub: return "\(user) subscribed\(tierName)"
        case .resub: return "\(user) resubscribed\(amount > 0 ? " for \(amount) months" : "")\(tierName)"
        case .giftSub: return "\(user) gifted \(amount) sub\(amount == 1 ? "" : "s")\(tierName)"
        case .cheer: return "\(user) cheered \(amount) bits"
        case .raid: return "\(user) is raiding with \(amount) viewer\(amount == 1 ? "" : "s")"
        }
    }
}

/// Someone connected to the channel's chat.
public struct Chatter: Sendable, Hashable, Identifiable {
    public var id: String
    public var login: String
    public var displayName: String

    public init(id: String, login: String, displayName: String) {
        self.id = id
        self.login = login
        self.displayName = displayName
    }
}

/// The channel's live stream, from Helix /streams.
public struct LiveStream: Sendable, Equatable {
    public var id: String
    public var startedAt: Date
    public var viewers: Int

    public init(id: String, startedAt: Date, viewers: Int) {
        self.id = id
        self.startedAt = startedAt
        self.viewers = viewers
    }
}

/// A hype train, from EventSub. Sent to the overlay as {"type":"hype"}.
public struct HypeTrain: Codable, Sendable, Equatable {
    public var active: Bool
    public var level: Int
    /// Points towards the next level, out of `goal`.
    public var progress: Int
    public var goal: Int
    public var total: Int
    public var expiresAt: Date?

    public init(active: Bool, level: Int, progress: Int = 0, goal: Int = 0, total: Int = 0, expiresAt: Date? = nil) {
        self.active = active
        self.level = level
        self.progress = progress
        self.goal = goal
        self.total = total
        self.expiresAt = expiresAt
    }

    public static let idle = HypeTrain(active: false, level: 0)
}

/// A chat message as the overlay draws it.
public struct OverlayChat: Codable, Sendable, Equatable {
    public struct Part: Codable, Sendable, Equatable {
        public var type: String
        public var text: String
        public var emote: String?
    }

    public var id: String
    public var name: String
    public var color: String?
    public var badges: [String]
    public var parts: [Part]

    public init(_ m: ChatMessage) {
        id = m.id
        name = m.displayName
        color = m.color
        badges = m.badges
        parts = m.parts.map {
            switch $0 {
            case .text(let t): return Part(type: "text", text: t, emote: nil)
            case .mention(let t): return Part(type: "mention", text: t, emote: nil)
            case .emote(let name, let id): return Part(type: "emote", text: name, emote: id)
            }
        }
    }
}

/// The message highlighted on stream, or none. Sent as {"type":"highlight"}.
public struct OverlayHighlight: Codable, Sendable, Equatable {
    public var message: OverlayChat?

    public init(_ message: ChatMessage?) { self.message = message.map(OverlayChat.init) }
}

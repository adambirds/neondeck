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
public struct TwitchGoal: Sendable, Hashable, Identifiable {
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
    ]
}

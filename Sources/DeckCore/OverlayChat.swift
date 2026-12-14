import Foundation
import TwitchKit

/// A chat message as the overlays draw it, sent as {"type":"chat","data":{...}}.
public struct OverlayChatMessage: Codable, Sendable, Equatable {
    public struct Part: Codable, Sendable, Equatable {
        public var text: String
        /// Twitch's emote ID when this part is an emote.
        public var emote: String?
    }

    public var id: String
    public var userID: String
    public var login: String
    public var name: String
    public var color: String?
    public var badges: [String]
    public var parts: [Part]
    /// When it arrived, in milliseconds since 1970.
    public var at: Double

    public init(_ message: ChatMessage) {
        id = message.id
        userID = message.userID
        login = message.login
        name = message.displayName
        color = message.color
        badges = message.badges
        parts = message.parts.map {
            switch $0 {
            case .text(let t), .mention(let t): return Part(text: t)
            case .emote(let name, let id): return Part(text: name, emote: id)
            }
        }
        at = (message.date.timeIntervalSince1970 * 1000).rounded()
    }
}

/// Changes to the overlays' chat.
public enum OverlayChatEvent: Sendable, Equatable {
    case message(OverlayChatMessage)
    case deleted(id: String)
    /// A ban or timeout: everything from this user goes.
    case userCleared(userID: String)
    case cleared
}

/// The recent chat the overlays show, so a page that loads mid-stream (a
/// scene coming on, a reload) starts with the conversation, not empty.
public struct OverlayChatLog: Sendable, Equatable {
    public static let limit = 40

    public private(set) var messages: [OverlayChatMessage] = []

    public init() {}

    public mutating func apply(_ event: OverlayChatEvent) {
        switch event {
        case .message(let m):
            messages.append(m)
            if messages.count > Self.limit { messages.removeFirst(messages.count - Self.limit) }
        case .deleted(let id): messages.removeAll { $0.id == id }
        case .userCleared(let userID): messages.removeAll { $0.userID == userID }
        case .cleared: messages = []
        }
    }
}

import DeckCore
import SwiftUI
import TwitchKit

/// Twitch chat with alerts mixed in, newest at the bottom, and a box to reply.
struct ChatFeedView: View {
    let twitch: TwitchStore
    var compact = false

    @State private var draft = ""
    @State private var banTarget: ChatMessage?

    var body: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: compact ? 6 : 8) {
                        if twitch.feed.isEmpty {
                            Text(emptyText)
                                .font(Neon.mono(11))
                                .foregroundStyle(Neon.dim)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 20)
                        }
                        ForEach(twitch.feed) { item in
                            row(item).id(item.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(10)
                }
                .scrollIndicators(.automatic)
                .onChange(of: twitch.feed.last?.id) {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .background(ChamferShape(cut: 10).fill(Color.black.opacity(0.35)))
            .overlay(ChamferShape(cut: 10).stroke(Neon.violet.opacity(0.35), lineWidth: 1))

            if let m = twitch.highlighted {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.inset.filled.and.person.filled").foregroundStyle(Neon.yellow)
                    Text("ON STREAM: \(m.displayName): \(m.text)").font(Neon.body(12, weight: .bold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Hide") { twitch.clearHighlight() }.controlSize(.small)
                }
                .padding(8)
                .background(ChamferShape(cut: 6).fill(Neon.yellow.opacity(0.12)))
                .overlay(ChamferShape(cut: 6).stroke(Neon.yellow.opacity(0.6), lineWidth: 1))
            }
            HStack(spacing: 8) {
                TextField("Send a message", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(Neon.body(compact ? 12 : 13, weight: .regular))
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "paperplane.fill") }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.violet)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || twitch.busy.contains("chat"))
                    .help("Send to chat as yourself")
            }
        }
        .confirmationDialog(
            "Ban \(banTarget?.displayName ?? "")?", isPresented: Binding(get: { banTarget != nil }, set: { if !$0 { banTarget = nil } }),
            presenting: banTarget
        ) { m in
            Button("Ban", role: .destructive) { twitch.timeout(m, seconds: nil) }
        } message: { _ in
            Text("They can't chat until you unban them on Twitch.")
        }
    }

    private var emptyText: String {
        switch twitch.chatState {
        case .connected: return "Chat is quiet. Messages show up here."
        case .connecting: return "Connecting to chat…"
        case .disconnected: return twitch.needsReauth ? "Sign in again to see chat." : "Chat isn't connected."
        }
    }

    private func send() {
        twitch.sendChat(draft)
        draft = ""
    }

    @ViewBuilder
    private func row(_ item: ChatFeedItem) -> some View {
        switch item {
        case .message(let m):
            ChatLine(message: m, size: compact ? 12 : 13)
                .padding(.vertical, 1)
                .background(twitch.highlighted?.id == m.id ? Neon.yellow.opacity(0.15) : .clear)
                .contentShape(Rectangle())
                .contextMenu { modMenu(m) }
        case .alert(let a, let test): AlertLine(alert: a, test: test, size: compact ? 12 : 13)
        }
    }

    /// Right-click a message: highlight it on stream, or moderate.
    @ViewBuilder
    private func modMenu(_ m: ChatMessage) -> some View {
        Button("Highlight on stream") { twitch.highlight(m) }
        Button("Shout out \(m.displayName)") { twitch.shoutout(m.login) }
        Button("Copy message") { copy(m.text) }
        if m.userID != twitch.user?.id {
            Divider()
            Button("Delete message") { twitch.deleteMessage(m) }
            Menu("Time out \(m.displayName)") {
                Button("1 minute") { twitch.timeout(m, seconds: 60) }
                Button("10 minutes") { twitch.timeout(m, seconds: 600) }
                Button("1 hour") { twitch.timeout(m, seconds: 3600) }
                Button("1 day") { twitch.timeout(m, seconds: 86400) }
            }
            Button("Ban \(m.displayName)…", role: .destructive) { banTarget = m }
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// One chat message: badges, coloured name, then the text with emotes.
struct ChatLine: View {
    let message: ChatMessage
    var size: CGFloat = 13

    var body: some View {
        FlowLayout(spacing: 3, lineSpacing: 2) {
            ForEach(Array(message.badges.compactMap(Self.badgeSymbol).enumerated()), id: \.offset) { _, badge in
                Image(systemName: badge.0).font(.system(size: size - 2, weight: .bold)).foregroundStyle(badge.1)
            }
            Text(message.displayName + ":")
                .font(Neon.body(size, weight: .bold))
                .foregroundStyle(Self.color(message.color))
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                switch token {
                case .word(let w, let mention):
                    Text(w)
                        .font(Neon.body(size, weight: mention ? .bold : .regular))
                        .foregroundStyle(mention ? Neon.cyan : .white)
                case .emote(let name, let id):
                    AsyncImage(url: ChatMessage.emoteURL(id)) { image in
                        image.resizable().interpolation(.high).scaledToFit()
                    } placeholder: {
                        Text(name).font(Neon.body(size, weight: .regular)).foregroundStyle(Neon.dim)
                    }
                    .frame(height: size + 10)
                    .help(name)
                }
            }
        }
        .textSelection(.enabled)
    }

    enum Token { case word(String, mention: Bool), emote(String, String) }

    /// Words wrap one at a time, so long messages flow onto new lines.
    private var tokens: [Token] {
        message.parts.flatMap { part -> [Token] in
            switch part {
            case .text(let t): return t.split(separator: " ").map { .word(String($0), mention: false) }
            case .mention(let m): return [.word(m, mention: true)]
            case .emote(let name, let id): return [.emote(name, id)]
            }
        }
    }

    static func badgeSymbol(_ id: String) -> (String, Color)? {
        switch id {
        case "broadcaster": return ("video.fill", Neon.red)
        case "moderator": return ("shield.fill", Neon.green)
        case "vip": return ("diamond.fill", Neon.magenta)
        case "subscriber", "founder": return ("star.fill", Neon.violet)
        default: return nil
        }
    }

    /// Twitch's "#RRGGBB", brightened a little so dark names stay readable.
    static func color(_ hex: String?) -> Color {
        guard let hex, hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return Neon.cyan }
        let r = Double((v >> 16) & 0xFF) / 255, g = Double((v >> 8) & 0xFF) / 255, b = Double(v & 0xFF) / 255
        let lift = max(0, 0.45 - (0.299 * r + 0.587 * g + 0.114 * b))
        return Color(red: min(1, r + lift), green: min(1, g + lift), blue: min(1, b + lift))
    }
}

/// An alert in the chat feed.
struct AlertLine: View {
    let alert: TwitchAlert
    let test: Bool
    var size: CGFloat = 13

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: Self.symbol(alert.kind))
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Self.color(alert.kind))
            VStack(alignment: .leading, spacing: 2) {
                Text((test ? "TEST · " : "") + alert.summary)
                    .font(Neon.body(size, weight: .heavy))
                    .foregroundStyle(Self.color(alert.kind))
                if !alert.message.isEmpty {
                    Text(alert.message).font(Neon.body(size - 1, weight: .regular)).foregroundStyle(.white.opacity(0.85))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(ChamferShape(cut: 6).fill(Self.color(alert.kind).opacity(0.12)))
        .overlay(ChamferShape(cut: 6).stroke(Self.color(alert.kind).opacity(0.6), lineWidth: 1))
    }

    static func symbol(_ kind: TwitchAlert.Kind) -> String {
        switch kind {
        case .follow: return "heart.fill"
        case .sub, .resub: return "star.fill"
        case .giftSub: return "gift.fill"
        case .cheer: return "diamond.fill"
        case .raid: return "person.3.fill"
        }
    }

    static func color(_ kind: TwitchAlert.Kind) -> Color {
        switch kind {
        case .follow: return Neon.cyan
        case .sub, .resub: return Neon.violet
        case .giftSub: return Neon.magenta
        case .cheer: return Neon.yellow
        case .raid: return Neon.red
        }
    }
}

/// Everyone connected to chat.
struct ChattersView: View {
    let twitch: TwitchStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "IN CHAT \(twitch.chatters.count)", accent: Neon.green)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if twitch.chatters.isEmpty {
                        Text(twitch.needsReauth ? "Sign in again to see who's here." : "Nobody in chat yet.")
                            .font(Neon.mono(11))
                            .foregroundStyle(Neon.dim)
                    }
                    ForEach(twitch.chatters) { chatter in
                        HStack(spacing: 6) {
                            Circle().fill(chatter.id == twitch.user?.id ? Neon.red : Neon.green)
                                .frame(width: 6, height: 6)
                            Text(chatter.displayName).font(Neon.body(12)).lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Asks to sign in again when the saved sign-in can't read chat yet.
struct ReauthBanner: View {
    let twitch: TwitchStore
    var onSignIn: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sign in to Twitch again to turn on chat, viewers and alerts.")
                .font(Neon.body(12, weight: .bold))
            Button("Sign in again") {
                twitch.signIn()
                onSignIn()
            }
            .buttonStyle(.borderedProminent)
            .tint(Neon.violet)
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferShape(cut: 8).fill(Neon.violet.opacity(0.15)))
        .overlay(ChamferShape(cut: 8).stroke(Neon.violet, lineWidth: 1))
    }
}

/// The deck tab's right-hand column: chat on top, who's in chat below.
struct ChatSidebar: View {
    let twitch: TwitchStore
    var onSignIn: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "CHAT", accent: Neon.violet,
                trailing: AnyView(chatStatus))
            if twitch.needsReauth { ReauthBanner(twitch: twitch, onSignIn: onSignIn) }
            if twitch.hypeTrain.active { HypeBar(train: twitch.hypeTrain) }
            ChatFeedView(twitch: twitch, compact: true)
                .frame(maxHeight: .infinity)
            ChattersView(twitch: twitch)
                .frame(height: 190)
        }
    }

    private var chatStatus: some View {
        let (text, color): (String, Color) =
            switch twitch.chatState {
            case .connected: ("LIVE", Neon.green)
            case .connecting: ("…", Neon.yellow)
            case .disconnected: ("OFF", Neon.red)
            }
        return Text(text).font(Neon.mono(10, weight: .bold)).foregroundStyle(color)
    }
}

/// The Chat tab: a big chat, who's in chat, and test buttons for the
/// alerts overlay.
struct ChatTabView: View {
    let twitch: TwitchStore
    var onSignIn: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "CHAT", accent: Neon.violet,
                    trailing: AnyView(
                        Button("Clear") { twitch.clearFeed() }
                            .buttonStyle(.borderless)
                            .font(Neon.mono(11, weight: .bold))
                            .foregroundStyle(Neon.dim)))
                if twitch.needsReauth { ReauthBanner(twitch: twitch, onSignIn: onSignIn) }
                if twitch.hypeTrain.active { HypeBar(train: twitch.hypeTrain) }
                ChatFeedView(twitch: twitch)
            }
            VStack(alignment: .leading, spacing: 18) {
                ChattersView(twitch: twitch).frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "TEST ALERTS", accent: Neon.yellow)
                    Text("Plays on the stream's alerts overlay.")
                        .font(Neon.mono(10))
                        .foregroundStyle(Neon.dim)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(TwitchAlert.Kind.allCases, id: \.self) { kind in
                            Button {
                                twitch.testAlert(kind)
                            } label: {
                                Label(kind.title, systemImage: AlertLine.symbol(kind))
                                    .frame(maxWidth: .infinity)
                            }
                            .tint(AlertLine.color(kind))
                            .controlSize(.small)
                        }
                    }
                }
            }
            .frame(width: 280)
        }
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            let extra = rows[rows.count - 1].items.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].items.isEmpty
            rows[rows.count - 1].items.append(i)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// A running hype train: level and progress to the next one.
struct HypeBar: View {
    let train: HypeTrain

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("HYPE TRAIN · LEVEL \(train.level)").font(Neon.mono(11, weight: .heavy)).foregroundStyle(Neon.magenta)
                Spacer()
                if let end = train.expiresAt {
                    Text(end, style: .timer).font(Neon.mono(11, weight: .bold)).foregroundStyle(Neon.dim)
                }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Neon.magenta.opacity(0.15))
                    Capsule().fill(LinearGradient(colors: [Neon.magenta, Neon.yellow], startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * (train.goal > 0 ? min(Double(train.progress) / Double(train.goal), 1) : 0))
                        .shadow(color: Neon.magenta, radius: 6)
                }
            }
            .frame(height: 8)
        }
        .padding(10)
        .background(ChamferShape(cut: 8).fill(Neon.magenta.opacity(0.1)))
        .overlay(ChamferShape(cut: 8).stroke(Neon.magenta.opacity(0.6), lineWidth: 1))
    }
}

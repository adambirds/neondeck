import DeckCore
import SwiftUI
import TwitchKit

/// Past streams on the left, the chosen one's recap on the right.
struct HistoryView: View {
    let sessions: StreamSessionStore
    @State private var selection: String?

    private var all: [StreamSession] { (sessions.current.map { [$0] } ?? []) + sessions.history }

    var body: some View {
        if all.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 40)).foregroundStyle(Neon.violet)
                Text("NO STREAMS YET").font(Neon.display(16, weight: .heavy)).tracking(2)
                Text("NeonDeck keeps a recap of every stream from now on.")
                    .font(Neon.body(13)).foregroundStyle(Neon.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: 20) {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(all) { s in
                            row(s)
                        }
                    }
                }
                .frame(width: 300)
                if let s = all.first(where: { $0.id == (selection ?? all.first?.id) }) {
                    ScrollView { RecapView(session: s, onDelete: s.isLive ? nil : { sessions.delete(s) }) }
                }
            }
        }
    }

    private func row(_ s: StreamSession) -> some View {
        let selected = s.id == (selection ?? all.first?.id)
        return Button {
            selection = s.id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(s.startedAt.formatted(date: .abbreviated, time: .shortened)).font(Neon.mono(11, weight: .bold))
                    Spacer()
                    if s.isLive {
                        Text("LIVE").font(Neon.mono(10, weight: .heavy)).foregroundStyle(Neon.red)
                    } else {
                        Text(DeckFormat.duration(s.duration)).font(Neon.mono(11)).foregroundStyle(Neon.dim)
                    }
                }
                Text(s.title.isEmpty ? "Untitled stream" : s.title).font(Neon.body(13)).lineLimit(1)
                Text("\(s.peakViewers) peak · \(s.newFollowers.count) follows · \(s.messageCount) msgs")
                    .font(Neon.mono(10)).foregroundStyle(Neon.dim)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChamferShape(cut: 8).fill(selected ? Neon.violet.opacity(0.25) : Neon.panel))
            .overlay(ChamferShape(cut: 8).stroke(selected ? Neon.violet : Neon.violet.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Everything about one stream, with a Discord-ready copy button.
struct RecapView: View {
    let session: StreamSession
    var onDelete: (() -> Void)? = nil
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(session.title.isEmpty ? "Untitled stream" : session.title)
                    .font(Neon.display(18, weight: .heavy))
                Text(
                    "\(session.startedAt.formatted(date: .complete, time: .shortened)) · \(DeckFormat.duration(session.duration))\(session.category.isEmpty ? "" : " · \(session.category)")"
                )
                .font(Neon.mono(11)).foregroundStyle(Neon.dim)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                stat("PEAK", "\(session.peakViewers)", Neon.cyan)
                stat("AVERAGE", "\(session.averageViewers)", Neon.cyan)
                stat("FOLLOWS", "\(session.newFollowers.count)", Neon.green)
                stat("SUBS", "\(session.subscribers.count + session.giftedSubs)", Neon.violet)
                stat("BITS", "\(session.totalBits)", Neon.yellow)
                stat("RAIDS", "\(session.raiders.count)", Neon.red)
                stat("MESSAGES", "\(session.messageCount)", Neon.magenta)
                stat("CHATTERS", "\(session.chatMessages.count)", Neon.magenta)
            }
            list("NEW FOLLOWERS", session.newFollowers, Neon.green)
            list("SUBS", session.subscribers, Neon.violet)
            list("GIFTED SUBS", session.gifters.map { "\($0.name) × \($0.count)" }, Neon.magenta)
            list("BITS", session.cheerers.map { "\($0.name) · \($0.bits)" }, Neon.yellow)
            list("RAIDS", session.raiders.map { "\($0.name) · \($0.viewers)" }, Neon.red)
            list("TOP CHATTERS", session.topChatters.prefix(10).map { "\($0.name) · \($0.messages)" }, Neon.cyan)
            if !session.clips.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeader(title: "CLIPS", accent: Neon.cyan)
                    ForEach(session.clips, id: \.self) { Link($0.absoluteString, destination: $0).font(Neon.mono(11)) }
                }
            }
            HStack {
                Button(copied ? "Copied" : "Copy recap for Discord") { copy() }
                    .buttonStyle(.borderedProminent)
                    .tint(Neon.violet)
                Spacer()
                if let onDelete {
                    Button("Delete", role: .destructive, action: onDelete)
                }
            }
        }
        .padding(.trailing, 6)
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value).font(Neon.display(22, weight: .heavy)).foregroundStyle(color).shadow(color: color, radius: 6)
            Text(label).font(Neon.mono(10, weight: .bold)).foregroundStyle(Neon.dim)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
        .overlay(ChamferShape(cut: 8).stroke(color.opacity(0.4), lineWidth: 1))
    }

    @ViewBuilder
    private func list(_ title: String, _ names: [String], _ color: Color) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHeader(title: "\(title) \(names.count)", accent: color)
                Text(names.joined(separator: "  ·  ")).font(Neon.body(13)).textSelection(.enabled)
            }
        }
    }

    private func copy() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(session.recapText, forType: .string)
        #else
        UIPasteboard.general.string = session.recapText
        #endif
        copied = true
    }
}

/// Shown once when a stream ends.
struct RecapSheet: View {
    let session: StreamSession
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("STREAM RECAP").font(Neon.display(16, weight: .heavy)).tracking(3).foregroundStyle(Neon.magenta)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            ScrollView { RecapView(session: session) }
        }
        .padding(24)
        .frame(width: 720, height: 640)
        .background(Neon.background)
        .preferredColorScheme(.dark)
    }
}

import DeckCore
import SwiftUI

/// Edits the overlay text. Changes stay as a draft until pushed, so viewers
/// never see half-typed text.
struct OverlayEditorView: View {
    let store: DeckStore
    @State private var draft = OverlayState()
    @State private var loaded = false

    private var dirty: Bool { draft.cleaned != store.overlay.cleaned }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeader(title: "OVERLAY TEXT", accent: Neon.yellow)
                field("Topic", note: "Starting Soon screen", text: $draft.topic)
                field("Now building", note: "Coding scene", text: $draft.nowBuilding)
                field("Now playing", note: "Gaming tag. Empty shows LIVE.", text: $draft.nowPlaying)
                field("Next stream", note: "Ending screen. Empty hides the panel.", text: $draft.nextStream)

                SectionHeader(title: "TICKER", accent: Neon.cyan)
                ForEach(draft.ticker.indices, id: \.self) { i in
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", i + 1)).font(Neon.mono(11)).foregroundStyle(Neon.dim)
                        NeonTextField(text: $draft.ticker[i], placeholder: "Ticker message")
                        iconButton("arrow.up", disabled: i == 0) { draft.ticker.swapAt(i, i - 1) }
                        iconButton("arrow.down", disabled: i == draft.ticker.count - 1) { draft.ticker.swapAt(i, i + 1) }
                        iconButton("trash", tint: Neon.red) { draft.ticker.remove(at: i) }
                    }
                }
                Button {
                    draft.ticker.append("")
                } label: {
                    Label("Add message", systemImage: "plus").font(Neon.mono(12, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Neon.cyan)
            }
            .padding(.bottom, 80)
        }
        .scrollIndicators(.never)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Text(dirty ? "Unsaved changes" : "Overlays are up to date")
                    .font(Neon.mono(11))
                    .foregroundStyle(dirty ? Neon.yellow : Neon.dim)
                Button {
                    store.reloadOverlays()
                } label: {
                    Label("Reload overlays", systemImage: "arrow.clockwise")
                }
                .help("Reload every overlay in OBS. Chat and the BRB timer carry on.")
                .disabled(!store.connection.isConnected)
                Spacer()
                Button("Revert") { draft = store.overlay }
                    .disabled(!dirty)
                Button {
                    store.updateOverlay(draft.cleaned)
                    draft = draft.cleaned
                    store.show("Overlay text pushed live")
                } label: {
                    Label("Push live", systemImage: "paperplane.fill").font(Neon.body(13, weight: .bold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Neon.magenta)
                .disabled(!dirty)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(12)
            .background(ChamferShape(cut: 8).fill(Neon.panel))
            .overlay(ChamferShape(cut: 8).stroke(Neon.magenta.opacity(dirty ? 0.8 : 0.3), lineWidth: 1))
        }
        .onAppear {
            if !loaded {
                draft = store.overlay
                loaded = true
            }
        }
    }

    private func field(_ title: String, note: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased()).font(Neon.display(11, weight: .heavy)).tracking(1.2)
                Text(note).font(Neon.mono(10)).foregroundStyle(Neon.dim)
            }
            NeonTextField(text: text, placeholder: title)
        }
    }

    private func iconButton(_ symbol: String, tint: Color = Neon.dim, disabled: Bool = false, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 22) }
            .buttonStyle(.plain)
            .foregroundStyle(tint)
            .disabled(disabled)
            .opacity(disabled ? 0.3 : 1)
    }
}

struct NeonTextField: View {
    @Binding var text: String
    let placeholder: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(Neon.body(15))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(ChamferShape(cut: 8).fill(Color.black.opacity(0.45)))
            .overlay(ChamferShape(cut: 8).stroke(focused ? Neon.cyan : Neon.cyan.opacity(0.25), lineWidth: 1))
            .focused($focused)
    }
}

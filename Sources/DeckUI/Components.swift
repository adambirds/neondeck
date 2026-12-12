import SwiftUI

/// "// SCENES" style section label with a fading rule.
struct SectionHeader: View {
    let title: String
    let accent: Color
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 10) {
            Text("// \(title)")
                .font(Neon.mono(12, weight: .bold))
                .tracking(3)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(accent)
                .shadow(color: accent.opacity(0.8), radius: 6)
            LinearGradient(colors: [accent.opacity(0.6), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)
            if let trailing { trailing }
        }
    }
}

/// What a tile shows as its icon.
enum TileIcon {
    case symbol(String)
    case image(Image)
}

/// The main deck button: chamfered, glows in its accent colour when active.
struct NeonTile<Footer: View>: View {
    let title: String
    let icon: TileIcon
    let accent: Color
    var active = false
    var busy = false
    var hint: String? = nil
    var height: CGFloat = 92
    let action: () -> Void
    @ViewBuilder var footer: () -> Footer

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    switch icon {
                    case .symbol(let name):
                        Image(systemName: name)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(active ? Color.black : accent)
                    case .image(let image):
                        image.resizable().interpolation(.high).frame(width: 30, height: 30)
                    }
                    if busy {
                        ProgressView().controlSize(.small).tint(active ? .black : accent)
                            .offset(x: 26, y: -10)
                    }
                }
                .frame(height: 30)
                Text(title.uppercased())
                    .font(Neon.display(12, weight: .heavy))
                    .tracking(1.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(active ? Color.black : Color.white)
                footer()
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                ChamferShape()
                    .fill(
                        active
                            ? AnyShapeStyle(LinearGradient(colors: [accent, accent.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                            : AnyShapeStyle(Neon.panel.opacity(hovering ? 1 : 0.85)))
            }
            .overlay {
                ChamferShape().stroke(accent.opacity(active ? 1 : (hovering ? 0.8 : 0.4)), lineWidth: 1.5)
            }
            .overlay(alignment: .topLeading) {
                if let hint {
                    Text(hint)
                        .font(Neon.mono(9))
                        .foregroundStyle(active ? Color.black.opacity(0.6) : Neon.dim)
                        .padding(6)
                }
            }
            .shadow(color: accent.opacity(active ? 0.75 : 0), radius: active ? 14 : 0)
            .contentShape(ChamferShape())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

extension NeonTile where Footer == EmptyView {
    init(
        title: String, icon: TileIcon, accent: Color, active: Bool = false, busy: Bool = false, hint: String? = nil,
        height: CGFloat = 92, action: @escaping () -> Void
    ) {
        self.init(
            title: title, icon: icon, accent: accent, active: active, busy: busy, hint: hint, height: height,
            action: action, footer: { EmptyView() })
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// A segmented audio meter: green, then yellow, then red near the top.
struct MeterBar: View {
    let level: Double
    var muted = false
    private let segments = 16

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { i in
                let threshold = Double(i) / Double(segments)
                let lit = level > threshold && !muted
                Rectangle()
                    .fill(color(for: i).opacity(lit ? 1 : 0.15))
                    .shadow(color: lit ? color(for: i) : .clear, radius: 3)
            }
        }
        .frame(height: 6)
        .animation(.linear(duration: 0.08), value: level)
    }

    private func color(for i: Int) -> Color {
        let f = Double(i) / Double(segments)
        return f < 0.65 ? Neon.green : (f < 0.85 ? Neon.yellow : Neon.red)
    }
}

/// A button that only fires after being held, for actions that go out to
/// viewers (go live, stop stream). The fill shows how long is left.
struct HoldButton: View {
    let title: String
    let subtitle: String
    let symbol: String
    let accent: Color
    var active = false
    var hint: String? = nil
    let action: () -> Void

    @State private var progress: CGFloat = 0
    @State private var hovering = false
    private let holdSeconds = 1.0

    var body: some View {
        ZStack(alignment: .leading) {
            ChamferShape().fill(active ? accent.opacity(0.9) : Neon.panel.opacity(0.85))
            GeometryReader { geo in
                accent.opacity(active ? 0.35 : 0.55)
                    .frame(width: geo.size.width * progress)
                    .clipShape(ChamferShape())
            }
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 22, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased()).font(Neon.display(13, weight: .heavy)).tracking(1.2)
                    Text(subtitle).font(Neon.mono(10)).opacity(0.75)
                }
                Spacer()
                if let hint { Text(hint).font(Neon.mono(9)).opacity(0.6) }
            }
            .foregroundStyle(active ? Color.black : Color.white)
            .padding(.horizontal, 14)
        }
        .frame(height: 64)
        .overlay { ChamferShape().stroke(accent.opacity(active || hovering ? 1 : 0.45), lineWidth: 1.5) }
        .shadow(color: accent.opacity(active ? 0.7 : 0), radius: 14)
        .contentShape(ChamferShape())
        .onHover { hovering = $0 }
        .onLongPressGesture(minimumDuration: holdSeconds, maximumDistance: 40) {
            action()
            withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
        } onPressingChanged: { pressing in
            if pressing {
                withAnimation(.linear(duration: holdSeconds)) { progress = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
            }
        }
        .help("Hold to \(title.lowercased())")
    }
}

/// Small status pill for the header.
struct StatusChip: View {
    let text: String
    let color: Color
    var pulsing = false

    @State private var on = false

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
                .shadow(color: color, radius: 4)
                .opacity(pulsing && on ? 0.3 : 1)
            Text(text).font(Neon.mono(11, weight: .bold)).foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().stroke(color.opacity(0.5), lineWidth: 1))
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever()) { on = true }
        }
    }
}

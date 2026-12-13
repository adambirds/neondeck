import DeckCore
import SwiftUI

/// Bitrate with a two-minute graph, drops, congestion and how hard the Mac
/// and OBS are working.
struct HealthSection: View {
    let stream: OutputStatus
    let health: StreamHealth

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "STREAM HEALTH", accent: levelColor)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(stream.active ? String(format: "%.0f", health.bitrateKbps) : "—")
                            .font(Neon.display(22, weight: .heavy))
                            .foregroundStyle(bitrateColor)
                            .shadow(color: bitrateColor, radius: 6)
                        Text("KBPS").font(Neon.mono(10, weight: .bold)).foregroundStyle(Neon.dim)
                    }
                    Sparkline(values: health.bitrateHistory, color: bitrateColor)
                        .frame(height: 34)
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(ChamferShape(cut: 8).fill(Neon.panel))
                .overlay(ChamferShape(cut: 8).stroke(bitrateColor.opacity(0.4), lineWidth: 1))
                .layoutPriority(1)
                stat("DROPPED", String(format: "%.1f%%", stream.droppedPercent), color(stream.droppedPercent, 1, 5))
                stat("CONGESTION", String(format: "%.0f%%", stream.congestion * 100), color(stream.congestion, 0.2, 0.5))
                stat("RENDER LAG", String(format: "%.1f%%", health.renderLagPercent), color(health.renderLagPercent, 2, 10))
                stat("ENCODER LAG", String(format: "%.1f%%", health.encoderLagPercent), color(health.encoderLagPercent, 2, 10))
                stat("CPU", String(format: "%.0f%%", health.cpuPercent), color(health.cpuPercent, 70, 90))
                stat("FPS", String(format: "%.0f", health.fps), health.fps > 0 && health.fps < 55 ? Neon.yellow : Neon.green)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .help(
            "Dropped: frames lost on the way to Twitch (network). Render lag: OBS couldn't draw frames in time. Encoder lag: the encoder fell behind."
        )
    }

    private var levelColor: Color {
        switch health.level(stream: stream) {
        case .good: return Neon.green
        case .warning: return Neon.yellow
        case .bad: return Neon.red
        }
    }

    private var bitrateColor: Color {
        guard stream.active else { return Neon.dim }
        return health.bitrateKbps < 500 ? Neon.red : health.bitrateKbps < 2500 ? Neon.yellow : Neon.cyan
    }

    private func color(_ value: Double, _ warn: Double, _ bad: Double) -> Color {
        value >= bad ? Neon.red : value >= warn ? Neon.yellow : Neon.green
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 6) {
            Text(value).font(Neon.display(16, weight: .heavy)).foregroundStyle(color).lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label).font(Neon.mono(9, weight: .bold)).foregroundStyle(Neon.dim).lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ChamferShape(cut: 8).fill(Neon.panel))
        .overlay(ChamferShape(cut: 8).stroke(color.opacity(0.35), lineWidth: 1))
    }
}

/// A small line graph, scaled to its own peak.
struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { g in
            let peak = max(values.max() ?? 0, 1)
            let step = values.count > 1 ? g.size.width / CGFloat(values.count - 1) : 0
            let points = values.enumerated().map { i, v in
                CGPoint(x: CGFloat(i) * step, y: g.size.height * (1 - CGFloat(v / peak)))
            }
            ZStack {
                Path { p in
                    guard let first = points.first else { return }
                    p.move(to: CGPoint(x: first.x, y: g.size.height))
                    points.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: points.last!.x, y: g.size.height))
                }
                .fill(LinearGradient(colors: [color.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let first = points.first else { return }
                    p.move(to: first)
                    points.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(color, lineWidth: 1.5)
                .shadow(color: color, radius: 3)
            }
        }
    }
}

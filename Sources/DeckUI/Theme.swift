import SwiftUI

/// The CAGWA cyberpunk palette and type, matching the overlays' theme.css.
public enum Neon {
    public static let cyan = Color(red: 0, green: 0.94, blue: 1)
    public static let magenta = Color(red: 1, green: 0.17, blue: 0.84)
    public static let yellow = Color(red: 0.97, green: 1, blue: 0.23)
    public static let red = Color(red: 1, green: 0.23, blue: 0.36)
    public static let green = Color(red: 0.23, green: 1, blue: 0.62)
    public static let violet = Color(red: 0.55, green: 0.36, blue: 1)
    public static let background = Color(red: 0.03, green: 0.024, blue: 0.07)
    public static let panel = Color(red: 0.07, green: 0.05, blue: 0.14)
    public static let dim = Color.white.opacity(0.55)

    /// Orbitron when the app bundle provides it, otherwise the system font.
    public static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .custom("Orbitron", size: size).weight(weight)
    }

    public static func mono(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    public static func body(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// Accent colours handed out to scene tiles in order.
    public static let cycle: [Color] = [cyan, magenta, yellow, violet, green, red]
}

/// A rectangle with its top-right and bottom-left corners cut off, like the
/// overlay panels.
public struct ChamferShape: Shape {
    public var cut: CGFloat

    public init(cut: CGFloat = 12) { self.cut = cut }

    public func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + cut))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - cut))
        p.closeSubpath()
        return p
    }
}

/// Dark backdrop with a faint perspective-free grid and a neon haze.
public struct NeonBackdrop: View {
    public init() {}

    public var body: some View {
        ZStack {
            Neon.background
            Canvas { ctx, size in
                let step: CGFloat = 28
                var grid = Path()
                var x: CGFloat = 0
                while x < size.width {
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                    x += step
                }
                var y: CGFloat = 0
                while y < size.height {
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    y += step
                }
                ctx.stroke(grid, with: .color(Neon.cyan.opacity(0.05)), lineWidth: 1)
            }
            RadialGradient(
                colors: [Neon.magenta.opacity(0.18), .clear], center: .topTrailing, startRadius: 0, endRadius: 600)
            RadialGradient(colors: [Neon.cyan.opacity(0.14), .clear], center: .bottomLeading, startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

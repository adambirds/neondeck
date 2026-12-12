// Draws the NeonDeck app icon (a neon 2x2 deck grid) and writes a 1024px PNG.
// Usage: swift scripts/make-icon.swift <output.png> [dev]
// "dev" adds a yellow DEV band, for local builds ("NeonDeck Dev").
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon.png"
let dev = CommandLine.arguments.dropFirst(2).first == "dev"

let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Rounded dark base with a magenta-to-cyan haze.
let inset: CGFloat = 100
let base = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let basePath = CGPath(roundedRect: base, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.addPath(basePath)
ctx.clip()
let colours = [
    NSColor(red: 0.10, green: 0.04, blue: 0.22, alpha: 1).cgColor,
    NSColor(red: 0.02, green: 0.02, blue: 0.06, alpha: 1).cgColor,
]
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])
ctx.resetClip()

// Four chamfered keys, each glowing in a CAGWA accent.
let accents: [NSColor] = [
    NSColor(red: 0, green: 0.94, blue: 1, alpha: 1),
    NSColor(red: 1, green: 0.17, blue: 0.84, alpha: 1),
    NSColor(red: 1, green: 0.17, blue: 0.84, alpha: 1),
    NSColor(red: 0.97, green: 1, blue: 0.23, alpha: 1),
]
let key: CGFloat = 270, gap: CGFloat = 60, cut: CGFloat = 52
let start = (size - key * 2 - gap) / 2
for (i, colour) in accents.enumerated() {
    let x = start + CGFloat(i % 2) * (key + gap)
    let y = start + CGFloat(1 - i / 2) * (key + gap)
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x, y: y + key))
    p.addLine(to: CGPoint(x: x + key - cut, y: y + key))
    p.addLine(to: CGPoint(x: x + key, y: y + key - cut))
    p.addLine(to: CGPoint(x: x + key, y: y))
    p.addLine(to: CGPoint(x: x + cut, y: y))
    p.addLine(to: CGPoint(x: x, y: y + cut))
    p.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 60, color: colour.cgColor)
    ctx.addPath(p)
    ctx.setFillColor(colour.withAlphaComponent(i == 0 ? 0.95 : 0.16).cgColor)
    ctx.fillPath()
    ctx.addPath(p)
    ctx.setStrokeColor(colour.cgColor)
    ctx.setLineWidth(16)
    ctx.strokePath()
    ctx.restoreGState()
}
if dev {
    let band = CGRect(x: 100, y: 140, width: size - 200, height: 170)
    NSColor(red: 0.97, green: 1, blue: 0.23, alpha: 1).setFill()
    NSBezierPath(rect: band).fill()
    let text = NSAttributedString(string: "DEV", attributes: [
        .font: NSFont.systemFont(ofSize: 130, weight: .black),
        .foregroundColor: NSColor(red: 0.02, green: 0.02, blue: 0.06, alpha: 1),
        .kern: 18,
    ])
    let t = text.size()
    text.draw(at: CGPoint(x: (size - t.width) / 2, y: band.midY - t.height / 2))
}

image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")

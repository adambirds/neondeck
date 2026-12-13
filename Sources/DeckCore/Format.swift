import Foundation
import OBSKit

public enum DeckFormat {
    /// "01:02:03.456" from obs-websocket becomes "01:02:03".
    public static func timecode(_ raw: String) -> String {
        guard let dot = raw.firstIndex(of: ".") else { return raw }
        return String(raw[..<dot])
    }

    /// Converts a linear audio peak (0...1) to a 0...1 meter fill over a
    /// -60 dB to 0 dB range.
    public static func meterLevel(peak: Double, floorDB: Double = -60) -> Double {
        guard peak > 0 else { return 0 }
        let db = 20 * log10(peak)
        return min(1, max(0, (db - floorDB) / -floorDB))
    }

    /// Reads InputVolumeMeters' `inputs` into input name -> meter fill,
    /// using the loudest channel's peak.
    public static func meterLevels(_ inputs: JSON) -> [String: Double] {
        var out: [String: Double] = [:]
        for input in inputs.array ?? [] {
            guard let name = input["inputName"]?.string else { continue }
            let peaks = (input["inputLevelsMul"]?.array ?? []).compactMap { $0[1]?.double }
            out[name] = meterLevel(peak: peaks.max() ?? 0)
        }
        return out
    }

    /// Like `meterLevels`, but from each channel's average loudness (RMS)
    /// rather than its peak, so short clicks and knocks barely register.
    /// The avatar uses this to tell speech from keyboard noise.
    public static func meterMagnitudes(_ inputs: JSON) -> [String: Double] {
        var out: [String: Double] = [:]
        for input in inputs.array ?? [] {
            guard let name = input["inputName"]?.string else { continue }
            let rms = (input["inputLevelsMul"]?.array ?? []).compactMap { $0[0]?.double }
            out[name] = meterLevel(peak: rms.max() ?? 0)
        }
        return out
    }

    /// An SF Symbol for a scene, picked from words in its name.
    public static func symbol(forScene name: String) -> String {
        let n = name.lowercased()
        if n.contains("start") { return "play.circle.fill" }
        if n.contains("gam") { return "gamecontroller.fill" }
        if n.contains("cod") { return "chevron.left.forwardslash.chevron.right" }
        if n.contains("chat") { return "bubble.left.and.bubble.right.fill" }
        if n.contains("brb") || n.contains("right back") { return "cup.and.saucer.fill" }
        if n.contains("end") { return "flag.checkered" }
        return "rectangle.on.rectangle"
    }

    /// "2h 14m", "45m" or "30s".
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let h = total / 3600, m = (total % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(total)s"
    }
}

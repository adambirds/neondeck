import Foundation
import OBSKit
import Testing

@testable import DeckCore

@Suite struct SettingsTests {
    @Test func sceneDisplayNameDropsPrefix() {
        let s = DeckSettings()
        #expect(s.displayName(forScene: "CAGWA | Just Chatting") == "Just Chatting")
        #expect(s.displayName(forScene: "Scene 2") == "Scene 2")
    }

    @Test func sourcesMapToTargetsAndBack() {
        let s = DeckSettings()
        #expect(s.source(for: .desktop) == "Main Display")
        #expect(s.source(for: .app(bundleID: "com.googlecode.iterm2")) == "Cap iTerm2")
        #expect(s.source(for: .app(bundleID: "com.unknown")) == nil)
        #expect(s.target(forSource: "Cap VS Code") == .app(bundleID: "com.microsoft.VSCode"))
        #expect(s.target(forSource: "Main Display") == .desktop)
        #expect(s.target(forSource: "Webcam") == nil)
        #expect(s.captureSources == ["Main Display", "Cap VS Code", "Cap iTerm2", "Cap Edge"])
    }

    @Test func oldSavedSettingsKeepDefaultsForNewFields() throws {
        let saved = Data(#"{"autoFollow":true,"apps":[{"bundleID":"a.b","name":"AB"}]}"#.utf8)
        let s = try JSONDecoder().decode(DeckSettings.self, from: saved)
        #expect(s.autoFollow)
        #expect(s.apps == [CaptureApp(bundleID: "a.b", name: "AB")])
        #expect(s.codingScene == "CAGWA | Coding")
        #expect(s.backgroundFilter == "Background Removal")
    }

    @Test func overlayCleanedDropsBlankTickerLines() {
        var o = OverlayState()
        o.ticker = ["  hi ", "", "   ", "there"]
        #expect(o.cleaned.ticker == ["hi", "there"])
    }
}

@Suite struct FormatTests {
    @Test func timecodeDropsMilliseconds() {
        #expect(DeckFormat.timecode("01:02:03.456") == "01:02:03")
        #expect(DeckFormat.timecode("00:00:00") == "00:00:00")
    }

    @Test func meterMapsDecibelsToFill() {
        #expect(DeckFormat.meterLevel(peak: 1) == 1)
        #expect(DeckFormat.meterLevel(peak: 0) == 0)
        #expect(DeckFormat.meterLevel(peak: 0.0001) == 0)  // -80 dB, below the floor
        // -30 dB is halfway up a -60 dB meter.
        #expect(abs(DeckFormat.meterLevel(peak: pow(10, -30.0 / 20)) - 0.5) < 0.0001)
    }

    @Test func meterLevelsUseLoudestChannel() {
        let inputs: JSON = [
            ["inputName": "Mic/Aux", "inputLevelsMul": [[0.1, 0.5, 0.5], [0.1, 1.0, 1.0]]],
            ["inputName": "PS5 Audio", "inputLevelsMul": []],
        ]
        let levels = DeckFormat.meterLevels(inputs)
        #expect(levels["Mic/Aux"] == 1)
        #expect(levels["PS5 Audio"] == 0)
    }

    @Test func sceneSymbols() {
        #expect(DeckFormat.symbol(forScene: "Gaming") == "gamecontroller.fill")
        #expect(DeckFormat.symbol(forScene: "BRB") == "cup.and.saucer.fill")
        #expect(DeckFormat.symbol(forScene: "Something") == "rectangle.on.rectangle")
    }
}

@Suite struct RelayTests {
    @Test func envelopeRoundTripsThroughJSON() throws {
        let e = DeckEnvelope(sender: "ipad", command: .switchView(.app(bundleID: "com.microsoft.VSCode"), switchScene: true))
        let json = try JSON(encoding: e)
        #expect(json["app"]?.string == "neondeck/1")
        #expect(DeckEnvelope.decode(json) == e)

        var o = OverlayState()
        o.topic = "Rust day"
        let overlay = DeckEnvelope(sender: "x", command: .setOverlay(o))
        #expect(DeckEnvelope.decode(try JSON(encoding: overlay)) == overlay)
    }

    @Test func otherCustomEventsAreIgnored() {
        #expect(DeckEnvelope.decode(["app": "something-else", "sender": "x"]) == nil)
        #expect(DeckEnvelope.decode(["hello": "world"]) == nil)
    }
}

@Suite struct HotkeyTests {
    @Test func defaultsCoverScenesAppsAndControls() {
        let d = HotkeyBinding.defaults(sceneCount: 6, appCount: 3)
        #expect(d.count == 6 + 3 + 5)
        #expect(Set(d.compactMap(\.combo)).count == d.count)  // no clashes
        #expect(d.first { $0.action == .toggleBackgroundRemoval }?.combo?.displayString == "⌃⌥⌘B")
        #expect(d.first?.combo?.displayString == "⌃⌥⌘1")
        #expect(d.first { $0.action == .app(0) }?.combo?.displayString == "⌃⌥1")
        #expect(d.first { $0.action == .desktop }?.combo?.displayString == "⌃⌥0")
        #expect(d.first { $0.action == .panic }?.combo?.displayString == "⌃⌥⌘P")
    }

    @Test func mergeKeepsCustomCombosAndAddsNewActions() {
        let custom = KeyCombo(keyCode: 122, modifiers: KeyCombo.command)  // ⌘F1
        let saved = [HotkeyBinding(action: .panic, combo: custom), HotkeyBinding(action: .scene(0), combo: nil)]
        let merged = HotkeyBinding.merge(saved: saved, sceneCount: 2, appCount: 1)
        #expect(merged.first { $0.action == .panic }?.combo == custom)
        #expect(merged.first { $0.action == .scene(0) }?.combo == nil)  // user cleared it
        #expect(merged.first { $0.action == .scene(1) }?.combo?.displayString == "⌃⌥⌘2")
        #expect(merged.count == 2 + 1 + 5)
    }

    @Test func mergeAddsBackgroundRemovalToOlderSavedHotkeys() {
        // Hotkeys saved before the background removal action existed.
        let saved = HotkeyBinding.defaults(sceneCount: 6, appCount: 3).filter { $0.action != .toggleBackgroundRemoval }
        let merged = HotkeyBinding.merge(saved: saved, sceneCount: 6, appCount: 3)
        #expect(merged.first { $0.action == .toggleBackgroundRemoval }?.combo?.displayString == "⌃⌥⌘B")
    }

    @Test func mergeDoesNotReuseATakenCombo() {
        let taken = KeyCombo(keyCode: 19, modifiers: KeyCombo.control | KeyCombo.option | KeyCombo.command)  // ⌃⌥⌘2
        let saved = [HotkeyBinding(action: .panic, combo: taken)]
        let merged = HotkeyBinding.merge(saved: saved, sceneCount: 2, appCount: 0)
        #expect(merged.first { $0.action == .scene(1) }?.combo == nil)
    }

    @Test func combosNeedAModifier() {
        #expect(!KeyCombo(keyCode: 0, modifiers: KeyCombo.shift).isUsable)
        #expect(KeyCombo(keyCode: 0, modifiers: KeyCombo.option).isUsable)
    }
}

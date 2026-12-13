import Foundation
import OBSKit
import Testing

@testable import DeckCore
import TwitchKit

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
        #expect(d.count == 6 + 3 + 12)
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
        #expect(merged.count == 2 + 1 + 12)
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

    @Test func twitchMarkerAndPresetsGetBindings() {
        let d = HotkeyBinding.defaults(sceneCount: 6, appCount: 3, presetCount: 2)
        #expect(d.first { $0.action == .twitchMarker }?.combo?.displayString == "⌃⌥⌘K")
        #expect(d.contains { $0.action == .twitchPreset(1) && $0.combo == nil })
        // Deleting a preset drops its binding.
        let merged = HotkeyBinding.merge(saved: d, sceneCount: 6, appCount: 3, presetCount: 1)
        #expect(!merged.contains { $0.action == .twitchPreset(1) })
        #expect(merged.contains { $0.action == .twitchPreset(0) })
    }

    @Test func combosNeedAModifier() {
        #expect(!KeyCombo(keyCode: 0, modifiers: KeyCombo.shift).isUsable)
        #expect(KeyCombo(keyCode: 0, modifiers: KeyCombo.option).isUsable)
    }
}

@Suite struct WindowChoiceTests {
    // Front to back: a VS Code window on the side screen was used last.
    let side = AppWindow(id: 1, displayUUID: "SIDE", screenName: "Side")
    let main = AppWindow(id: 2, displayUUID: "MAIN", screenName: "Main")
    let mainBack = AppWindow(id: 3, displayUUID: "MAIN", screenName: "Main")
    let hidden = AppWindow(id: 4, displayUUID: "MAIN", onScreen: false)

    @Test func prefersFrontWindowOnStreamScreen() {
        let pick = WindowChoice.pick(from: [side, main, mainBack], pinned: nil, streamDisplay: "MAIN", explicit: false)
        #expect(pick?.id == 2)
    }

    @Test func anyScreenTakesFrontWindow() {
        let pick = WindowChoice.pick(from: [side, main], pinned: nil, streamDisplay: nil, explicit: false)
        #expect(pick?.id == 1)
    }

    @Test func pinnedWindowWinsOnAnyScreen() {
        let pick = WindowChoice.pick(from: [main, side], pinned: 1, streamDisplay: "MAIN", explicit: false)
        #expect(pick?.id == 1)
    }

    @Test func closedPinFallsBackToStreamScreen() {
        let pick = WindowChoice.pick(from: [side, main], pinned: 99, streamDisplay: "MAIN", explicit: false)
        #expect(pick?.id == 2)
    }

    @Test func offStreamAppOnlyShownWhenAskedFor() {
        #expect(WindowChoice.pick(from: [side], pinned: nil, streamDisplay: "MAIN", explicit: false) == nil)
        #expect(WindowChoice.pick(from: [side], pinned: nil, streamDisplay: "MAIN", explicit: true)?.id == 1)
    }

    @Test func hiddenWindowsOnlyAsLastResort() {
        #expect(WindowChoice.pick(from: [hidden], pinned: nil, streamDisplay: "MAIN", explicit: false) == nil)
        #expect(WindowChoice.pick(from: [hidden], pinned: nil, streamDisplay: "MAIN", explicit: true)?.id == 4)
        #expect(WindowChoice.pick(from: [hidden], pinned: 4, streamDisplay: "MAIN", explicit: false)?.id == 4)
    }

    @Test func windowBelongsToScreenWithMostOfIt() {
        let displays = [
            (uuid: "LEFT", bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080)),
            (uuid: "MAIN", bounds: CGRect(x: 0, y: 0, width: 2560, height: 1440)),
        ]
        #expect(WindowChoice.display(for: CGRect(x: -300, y: 100, width: 1000, height: 800), in: displays) == "MAIN")
        #expect(WindowChoice.display(for: CGRect(x: -1800, y: 100, width: 1000, height: 800), in: displays) == "LEFT")
        #expect(WindowChoice.display(for: CGRect(x: 9000, y: 0, width: 400, height: 400), in: displays) == nil)
    }

    @Test func labelFallsBackToSize() {
        #expect(AppWindow(id: 1, title: "main.swift — neondeck", screenName: "MAG").label == "main.swift — neondeck — MAG")
        #expect(AppWindow(id: 1, title: "", width: 1200, height: 800).label == "Window 1200×800")
    }

    @Test func streamScreenSettingRoundTripsAndDefaults() throws {
        var s = DeckSettings()
        #expect(s.streamScreen == .desktopCapture)
        s.streamScreen = .display(uuid: "ABC")
        let back = try JSONDecoder().decode(DeckSettings.self, from: JSONEncoder().encode(s))
        #expect(back.streamScreen == .display(uuid: "ABC"))
    }
}

@Suite struct TwitchPresetTests {
    let coding = TwitchPreset(
        name: "Coding", title: "Building NeonDeck",
        category: TwitchCategory(id: "1469308723", name: "Software and Game Development"), tags: ["Swift"],
        scene: "CAGWA | Coding")

    @Test func applyingKeepsContentLabels() {
        let current = ChannelInfo(title: "Old", category: nil, tags: [], labels: ["Gambling"])
        let applied = coding.applied(to: current)
        #expect(applied.title == "Building NeonDeck")
        #expect(applied.category?.id == "1469308723")
        #expect(applied.labels == ["Gambling"])
        #expect(coding.matches(applied))
        #expect(!coding.matches(current))
    }

    @Test func settingsSurviveOlderSavesAndRoundTrip() throws {
        let old = try JSONDecoder().decode(TwitchSettings.self, from: Data(#"{"clientID":"abc"}"#.utf8))
        #expect(old.clientID == "abc")
        #expect(old.offerPresetOnScene)
        #expect(old.presets.isEmpty)

        var s = TwitchSettings()
        s.presets = [coding]
        let back = try JSONDecoder().decode(TwitchSettings.self, from: JSONEncoder().encode(s))
        #expect(back.presets == [coding])
    }
}

@Suite struct AvatarTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 0)
    let loud = VoiceDetector.level(forDB: -25)
    let quiet = VoiceDetector.level(forDB: -55)

    private func run(_ levels: [Double], step: TimeInterval = 0.05) -> [(talking: Bool, shouting: Bool)] {
        var v = VoiceDetector(talkDB: -38, shoutDB: -12)
        return levels.enumerated().map { i, level in v.update(level: level, at: t0.addingTimeInterval(Double(i) * step)) }
    }

    @Test func aKeyClickDoesNotTalk() {
        // One 50 ms meter frame of noise, then quiet.
        #expect(run([loud, quiet, quiet, quiet]).allSatisfy { !$0.talking })
    }

    @Test func sustainedSpeechTalksAndHoldsBetweenSyllables() {
        let r = run([loud, loud, loud, quiet, quiet, loud, loud, quiet, quiet, quiet, quiet, quiet, quiet, quiet])
        #expect(!r[1].talking)  // still within the onset
        #expect(r[2].talking)
        #expect(r[4].talking)  // held over the gap
        #expect(r[6].talking)
        #expect(!r[13].talking)  // quiet long enough to close
    }

    @Test func shoutingNeedsToBeLoudAndLasting() {
        let shout = VoiceDetector.level(forDB: -6)
        let r = run([shout, shout, shout, loud])
        #expect(r[2].shouting && r[2].talking)
        #expect(run([shout, quiet, quiet]).allSatisfy { !$0.shouting })
    }

    @Test func magnitudesUseAverageNotPeak() throws {
        let json = try JSON.parse(#"[{"inputName":"Mic/Aux","inputLevelsMul":[[0.001,0.9,0.9],[0.002,0.8,0.8]]}]"#)
        let peak = DeckFormat.meterLevels(json)["Mic/Aux"] ?? 0
        let rms = DeckFormat.meterMagnitudes(json)["Mic/Aux"] ?? 0
        #expect(peak > 0.9)
        #expect(rms < 0.15)  // 0.002 is about -54 dB
    }

    @Test func avatarSettingsDefaultForOlderSaves() throws {
        let s = try JSONDecoder().decode(DeckSettings.self, from: Data("{}".utf8))
        #expect(s.avatarSource == "Avatar")
        #expect(s.avatarStyle == "robot")
        #expect(s.avatarTalkDB == -38)
        #expect(s.avatarSleepsOnBRB)
    }

    @Test func moodHotkeysDefault() {
        let d = HotkeyBinding.defaults(sceneCount: 6, appCount: 3)
        #expect(d.first { $0.action == .mood(.happy) }?.combo?.displayString == "⌃⌥⌘H")
        #expect(d.first { $0.action == .cycleCamera }?.combo?.displayString == "⌃⌥⌘C")
        #expect(Set(d.compactMap(\.combo)).count == d.compactMap(\.combo).count)
    }
}

@Suite struct ChatSettingsTests {
    @Test func olderTwitchSettingsGetChatDefaults() throws {
        let s = try JSONDecoder().decode(TwitchSettings.self, from: Data(#"{"clientID":"x"}"#.utf8))
        #expect(s.clientID == "x")
        #expect(s.chatSound)
        #expect(s.chatSoundName == "Pop")
        #expect(s.alertsOnStream)
    }

    @Test func alertsEncodeForTheOverlay() throws {
        let a = TwitchAlert(id: "1", kind: .giftSub, user: "G", amount: 3, tier: "1000", date: Date(timeIntervalSince1970: 0))
        let json = String(decoding: try JSONEncoder().encode(a), as: UTF8.self)
        #expect(json.contains(#""kind":"giftSub""#))
        #expect(json.contains(#""amount":3"#))
    }
}

@MainActor
@Suite struct StreamSessionTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sessions-\(UUID().uuidString)")
    }

    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func sessionSurvivesARestartAndEndsWhenOffline() {
        let dir = folder()
        let store = StreamSessionStore(folder: dir)
        store.obsStreamStarted(now: start)
        store.twitchPolled(live: LiveStream(id: "s1", startedAt: start, viewers: 5), followers: 100, channel: nil)
        store.record(TwitchAlert(kind: .follow, user: "Fan"))
        store.record(TwitchAlert(kind: .cheer, user: "Rich", amount: 100))
        store.record(TwitchAlert(kind: .cheer, user: "Rich", amount: 50))
        store.recordChat(from: "Fan")
        store.flush()

        // NeonDeck restarts mid-stream.
        let again = StreamSessionStore(folder: dir)
        #expect(again.current?.twitchStreamID == "s1")
        #expect(again.current?.newFollowers == ["Fan"])
        again.twitchPolled(live: LiveStream(id: "s1", startedAt: start, viewers: 9), followers: 101, channel: nil)
        #expect(again.current?.peakViewers == 9)
        #expect(again.current?.cheerers.first?.bits == 150)

        again.twitchPolled(live: nil, followers: 101, channel: nil)
        #expect(again.current != nil)  // one offline poll can be a blip
        again.twitchPolled(live: nil, followers: 101, channel: nil)
        #expect(again.current == nil)
        #expect(again.justEnded?.id == again.history.first?.id)
        #expect(StreamSessionStore(folder: dir).history.count == 1)
    }

    @Test func aNewTwitchStreamEndsTheOldSession() {
        let store = StreamSessionStore(folder: folder())
        store.twitchPolled(live: LiveStream(id: "a", startedAt: start, viewers: 1), followers: nil, channel: nil)
        store.twitchPolled(live: LiveStream(id: "b", startedAt: start + 9000, viewers: 1), followers: nil, channel: nil)
        #expect(store.current?.twitchStreamID == "b")
        #expect(store.history.map(\.twitchStreamID) == ["a"])
    }

    @Test func aStreamThatEndedWhileClosedEndsWhenLastSeen() {
        let dir = folder()
        let store = StreamSessionStore(folder: dir)
        store.twitchPolled(
            live: LiveStream(id: "s1", startedAt: start, viewers: 3), followers: nil, channel: nil, now: start + 3600)
        store.flush()

        // NeonDeck was quit and opened three days later.
        let later = start + 3 * 86400
        let again = StreamSessionStore(folder: dir)
        again.twitchPolled(live: nil, followers: nil, channel: nil, now: later)
        again.twitchPolled(live: nil, followers: nil, channel: nil, now: later + 30)
        #expect(again.history.first?.endedAt == start + 3630)
        #expect(again.justEnded == nil)  // no recap for an old stream
    }

    @Test func creditsAndRecapListEveryone() {
        var s = StreamSession(startedAt: start, title: "Coding night")
        s.alerts = [
            TwitchAlert(kind: .follow, user: "A"), TwitchAlert(kind: .follow, user: "a"),
            TwitchAlert(kind: .giftSub, user: "G", amount: 5), TwitchAlert(kind: .raid, user: "R", amount: 20),
        ]
        s.chatMessages = ["X": 3, "Y": 7]
        #expect(s.credits.followers == ["A"])
        #expect(s.credits.gifters == ["G × 5"])
        #expect(s.credits.chatters == ["Y", "X"])
        #expect(s.recapText.contains("Raids: R (20)"))
        #expect(AvatarMood.reaction(to: TwitchAlert(kind: .raid, user: "R")) == .shocked)
        #expect(AvatarMood.reaction(to: TwitchAlert(kind: .follow, user: "F")) == .happy)
    }
}

@Suite struct HealthTests {
    @Test func levelsFlagDropsAndLowBitrate() {
        var h = StreamHealth()
        h.bitrateKbps = 6000
        var live = OutputStatus(active: true, timecode: "00:10:00", skippedFrames: 0, totalFrames: 1000)
        #expect(h.level(stream: live) == .good)
        live.skippedFrames = 20
        #expect(h.level(stream: live) == .warning)
        live.skippedFrames = 80
        #expect(h.level(stream: live) == .bad)
        live.skippedFrames = 0
        h.bitrateKbps = 0
        #expect(h.level(stream: live) == .good)  // just started: no readings yet
        h.bitrateHistory = [6000, 4000, 900, 300, 200]
        h.bitrateKbps = 200
        #expect(h.level(stream: live) == .bad)
        #expect(h.level(stream: OutputStatus()) == .good)  // offline: bitrate doesn't matter
    }
}

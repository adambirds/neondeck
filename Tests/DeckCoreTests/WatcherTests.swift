import Foundation
import Testing

@testable import DeckCore
import TwitchKit

@Suite struct NetworkWatchTests {
    private func status(skipped: Int, total: Int, congestion: Double = 0) -> OutputStatus {
        OutputStatus(active: true, timecode: "", skippedFrames: skipped, totalFrames: total, congestion: congestion)
    }

    @Test func needsFifteenSecondsBeforeJudging() {
        var w = NetworkWatch()
        let t0 = Date()
        w.add(status(skipped: 0, total: 0), at: t0)
        w.add(status(skipped: 300, total: 600), at: t0.addingTimeInterval(10))
        #expect(w.warning(bitrateKbps: 6000) == nil)
    }

    @Test func warnsOnRecentDropsAndSuggestsABitrate() {
        var w = NetworkWatch()
        let t0 = Date()
        // 1000 frames dropped long ago don't count: only the last 30 s.
        w.add(status(skipped: 1000, total: 10000), at: t0)
        for i in 1...20 {
            w.add(status(skipped: 1000 + i * 3, total: 10000 + i * 60), at: t0.addingTimeInterval(Double(i) * 2))
        }
        let warning = w.warning(bitrateKbps: 6000)
        #expect(warning?.kind == .network)
        #expect(warning?.detail.contains("4500 kbps") == true)
    }

    @Test func quietWhenHealthy() {
        var w = NetworkWatch()
        let t0 = Date()
        for i in 0...20 { w.add(status(skipped: 0, total: i * 60, congestion: 0.05), at: t0.addingTimeInterval(Double(i))) }
        #expect(w.warning(bitrateKbps: 6000) == nil)
    }

    @Test func warnsOnSustainedCongestion() {
        var w = NetworkWatch()
        let t0 = Date()
        for i in 0...20 { w.add(status(skipped: 0, total: i * 60, congestion: 0.6), at: t0.addingTimeInterval(Double(i))) }
        #expect(w.warning(bitrateKbps: 1000)?.detail.hasPrefix("Congestion") == true)
    }

    @Test func resetsWhenTheStreamStopsOrRestarts() {
        var w = NetworkWatch()
        let t0 = Date()
        w.add(status(skipped: 0, total: 1000), at: t0)
        w.add(status(skipped: 0, total: 10), at: t0.addingTimeInterval(1))
        #expect(w.samples.count == 1)
        w.add(OutputStatus(), at: t0.addingTimeInterval(2))
        #expect(w.samples.isEmpty)
    }
}

@Suite struct CaptureWatchTests {
    @Test func restartsAfterRepeatedMissesThenGivesUp() {
        var w = CaptureWatch()
        var t = Date()
        func tick(_ picture: Bool?) -> CaptureWatch.Action {
            t = t.addingTimeInterval(2)
            return w.check(hasPicture: picture, at: t)
        }
        #expect(tick(false) == .none)
        #expect(tick(false) == .none)
        #expect(tick(false) == .restart)
        // The restart gets time to work.
        #expect(tick(false) == .none)
        #expect(tick(false) == .none)
        #expect(tick(false) == .none)
        #expect(tick(false) == .restart)
        for _ in 0..<3 { #expect(tick(false) == .none) }
        #expect(tick(false) == .giveUp)
        #expect(tick(false) == .none)  // says so once
        #expect(tick(true) == .recovered)
        #expect(tick(true) == .none)
    }

    @Test func leavingTheSceneWhileDownClearsTheWarning() {
        var w = CaptureWatch()
        var t = Date()
        func tick(_ picture: Bool?) -> CaptureWatch.Action {
            t = t.addingTimeInterval(2)
            return w.check(hasPicture: picture, at: t)
        }
        for _ in 0..<2 { _ = tick(false) }
        #expect(tick(false) == .restart)
        #expect(tick(nil) == .stopped)
        #expect(tick(nil) == .none)
    }

    @Test func aBlipDoesNothing() {
        var w = CaptureWatch()
        let t = Date()
        func c(_ picture: Bool?) -> CaptureWatch.Action { w.check(hasPicture: picture, at: t) }
        #expect(c(false) == .none)
        #expect(c(true) == .none)
        // Off screen (nil) resets the count too.
        #expect(c(false) == .none)
        #expect(c(nil) == .none)
        #expect(w.misses == 0)
    }
}

@Suite struct MutedMicWatchTests {
    @Test func warnsAfterThirtySecondsLiveOnATalkingScene() {
        var w = MutedMicWatch()
        let t0 = Date()
        func u(live: Bool, muted: Bool, quietScene: Bool, at: Date) -> Bool {
            w.update(live: live, muted: muted, quietScene: quietScene, at: at)
        }
        #expect(!u(live: true, muted: true, quietScene: false, at: t0))
        #expect(!u(live: true, muted: true, quietScene: false, at: t0.addingTimeInterval(29)))
        #expect(u(live: true, muted: true, quietScene: false, at: t0.addingTimeInterval(30)))
        // Moving to BRB (quiet) clears it and starts over.
        #expect(!u(live: true, muted: true, quietScene: true, at: t0.addingTimeInterval(31)))
        #expect(!u(live: true, muted: true, quietScene: false, at: t0.addingTimeInterval(32)))
    }

    @Test func offlineOrUnmutedNeverWarns() {
        var w = MutedMicWatch()
        let t0 = Date()
        func u(live: Bool, muted: Bool, quietScene: Bool, at: Date) -> Bool {
            w.update(live: live, muted: muted, quietScene: quietScene, at: at)
        }
        #expect(!u(live: false, muted: true, quietScene: false, at: t0))
        #expect(!u(live: false, muted: true, quietScene: false, at: t0.addingTimeInterval(60)))
        #expect(!u(live: true, muted: false, quietScene: false, at: t0.addingTimeInterval(120)))
    }

    @Test func quietScenesComeFromSettings() {
        let s = DeckSettings()
        #expect(s.quietScenes.contains("CAGWA | Starting Soon") && s.quietScenes.contains("CAGWA | BRB"))
        #expect(!s.quietScenes.contains("CAGWA | Gaming"))
    }
}

@Suite struct OverlayChatTests {
    private func message(_ id: String, user: String = "1") -> OverlayChatMessage {
        OverlayChatMessage(
            ChatMessage(
                id: id, userID: user, login: "u\(user)", displayName: "U\(user)",
                parts: [.text("hi "), .emote(name: "Kappa", id: "25"), .mention("@x")],
                date: Date(timeIntervalSince1970: 1)))
    }

    @Test func convertsParts() {
        let m = message("a")
        #expect(m.parts.map(\.text) == ["hi ", "Kappa", "@x"])
        #expect(m.parts[1].emote == "25" && m.parts[0].emote == nil)
        #expect(m.at == 1000)
    }

    @Test func keepsTheLatestAndFollowsModeration() {
        var log = OverlayChatLog()
        for i in 0..<45 { log.apply(.message(message("m\(i)", user: i == 44 ? "bad" : "1"))) }
        #expect(log.messages.count == OverlayChatLog.limit)
        #expect(log.messages.first?.id == "m5")
        log.apply(.deleted(id: "m10"))
        #expect(!log.messages.contains { $0.id == "m10" })
        log.apply(.userCleared(userID: "bad"))
        #expect(!log.messages.contains { $0.userID == "bad" })
        log.apply(.cleared)
        #expect(log.messages.isEmpty)
    }
}

@Suite struct TwitchCategoryTests {
    @MainActor @Test func nonGameCategoriesSkipTheCaptureCheck() {
        #expect(TwitchStore.nonGameCategories.contains("Just Chatting"))
        #expect(TwitchStore.nonGameCategories.contains("Software and Game Development"))
        #expect(!TwitchStore.nonGameCategories.contains("Grand Theft Auto VI"))
    }
}

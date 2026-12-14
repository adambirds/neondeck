import DeckCore
import Foundation
import UserNotifications

/// Shows deck warnings as quiet macOS notifications: no sound, and a
/// notification never takes focus from the game or the app in front.
@MainActor
final class WarningNotifier {
    /// The same kind of warning notifies at most this often.
    static let cooldown: TimeInterval = 300

    private var lastShown: [DeckWarning.Kind: Date] = [:]
    private var authorised = false

    /// Notifications need a real app bundle (not `swift run`).
    private var available: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func requestPermission() {
        guard available, !authorised else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            Task { @MainActor in self.authorised = granted }
        }
    }

    func post(_ warning: DeckWarning) {
        guard available else { return }
        requestPermission()  // in case they were turned on since launch
        let now = Date()
        if let last = lastShown[warning.kind], now.timeIntervalSince(last) < Self.cooldown { return }
        lastShown[warning.kind] = now
        let content = UNMutableNotificationContent()
        content.title = warning.title
        content.body = warning.detail
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: "neondeck.\(warning.kind.rawValue)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

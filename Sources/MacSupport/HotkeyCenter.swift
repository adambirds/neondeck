#if os(macOS)
import Carbon.HIToolbox
import DeckCore

/// Registers system-wide hotkeys with Carbon's RegisterEventHotKey, which
/// works without Accessibility permission.
@MainActor
public final class HotkeyCenter {
    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: HotkeyAction] = [:]
    private var handlerRef: EventHandlerRef?
    private let onHotkey: @MainActor (HotkeyAction) -> Void
    /// Combos macOS or another app refused (already taken).
    public private(set) var failed: [HotkeyAction] = []

    public init(onHotkey: @escaping @MainActor (HotkeyAction) -> Void) {
        self.onHotkey = onHotkey
        installHandler()
    }

    public func register(_ bindings: [HotkeyBinding]) {
        unregisterAll()
        failed = []
        var nextID: UInt32 = 1
        for binding in bindings {
            guard let combo = binding.combo, combo.isUsable else { continue }
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4E_44_43_4B), id: nextID)  // "NDCK"
            let status = RegisterEventHotKey(
                combo.keyCode, combo.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
                actions[nextID] = binding.action
            } else {
                failed.append(binding.action)
            }
            nextID += 1
        }
    }

    public func unregisterAll() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs = []
        actions = [:]
    }

    fileprivate func fire(id: UInt32) {
        if let action = actions[id] { onHotkey(action) }
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr else { return status }
                let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
                let id = hotKeyID.id
                // Carbon delivers hotkey events on the main thread.
                MainActor.assumeIsolated { center.fire(id: id) }
                return noErr
            }, 1, &spec, context, &handlerRef)
    }
}
#endif

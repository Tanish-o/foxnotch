import AppKit
import Carbon.HIToolbox
import Observation

/// System-wide shortcuts through Carbon's `RegisterEventHotKey`, which is
/// public, works in the background and needs no Accessibility permission.
@MainActor
@Observable
final class HotKeyManager {
    static let shared = HotKeyManager()

    /// Shortcuts macOS refused, usually because another app owns them.
    private(set) var unavailable: Set<ShortcutAction> = []

    @ObservationIgnored var onAction: ((ShortcutAction) -> Void)?
    @ObservationIgnored private var registered: [UInt32: (ref: EventHotKeyRef, action: ShortcutAction)] = [:]
    @ObservationIgnored private var current: [ShortcutAction: KeyShortcut] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var nextID: UInt32 = 1
    @ObservationIgnored private var isSuspended = false

    private static let signature: OSType = 0x46584E54 // "FXNT"

    func register(_ shortcuts: [ShortcutAction: KeyShortcut]) {
        current = shortcuts
        guard !isSuspended else { return }
        installHandlerIfNeeded()
        unregisterAll()

        var failed: Set<ShortcutAction> = []
        for (action, shortcut) in shortcuts.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let id = nextID
            nextID += 1
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode, shortcut.modifiers,
                EventHotKeyID(signature: Self.signature, id: id),
                GetApplicationEventTarget(), 0, &ref
            )
            if status == noErr, let ref {
                registered[id] = (ref, action)
            } else {
                failed.insert(action)
                Log.hotkeys.error("Shortcut \(shortcut.display, privacy: .public) unavailable (\(status))")
            }
        }
        unavailable = failed
    }

    /// Lets the shortcut recorder capture keys that are currently registered.
    func suspend() {
        isSuspended = true
        unregisterAll()
    }

    func resume() {
        isSuspended = false
        register(current)
    }

    private func unregisterAll() {
        for entry in registered.values {
            UnregisterEventHotKey(entry.ref)
        }
        registered.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, &handler)
    }

    fileprivate func handle(id: UInt32) {
        guard let action = registered[id]?.action else { return }
        onAction?(action)
    }
}

private func hotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
    )
    guard status == noErr else { return status }
    MainActor.assumeIsolated {
        HotKeyManager.shared.handle(id: hotKeyID.id)
    }
    return noErr
}

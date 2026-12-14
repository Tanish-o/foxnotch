import AppKit
import AudioToolbox
import CoreAudio

/// Handles the volume and brightness keys itself so macOS doesn't show its
/// own Sound / Display indicators, and only the FOXNOTCH island shows the
/// change.
///
/// macOS has no setting or API to hide those indicators. An event tap
/// (public API, Accessibility permission) sees the keys first; FOXNOTCH
/// consumes them and applies the same change itself, like the system does:
/// - up / down: one of 16 steps; Shift-Option: quarter steps
/// - volume up while muted unmutes; the mute key toggles mute
/// - Option alone is passed through (it opens Sound / Displays settings)
/// Volume is set through Core Audio (public). Brightness is set through
/// `DisplayBrightness` (private DisplayServices, the one maintainer-approved
/// exception); if that isn't available the brightness keys go to macOS.
///
/// Safety: whenever a key can't be applied (output without adjustable
/// volume, no built-in display, any failure) it is passed through
/// untouched and macOS handles it as usual. The keys are never blocked. If
/// the system disables the tap it is re-enabled.
@MainActor
final class SystemKeyHandler {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Which keys to handle.
    var handlesVolume = false
    var handlesBrightness = false
    /// Called after a key was handled, so the island can show the level
    /// even when it didn't change (already at 0% or 100%).
    var onVolume: (() -> Void)?
    var onBrightness: (() -> Void)?

    // From IOKit/hidsystem/ev_keymap.h.
    private static let systemDefinedType: UInt32 = 14       // NX_SYSDEFINED
    private static let auxControlButtonsSubtype: Int16 = 8   // NX_SUBTYPE_AUX_CONTROL_BUTTONS
    private static let soundUp = 0                            // NX_KEYTYPE_SOUND_UP
    private static let soundDown = 1                          // NX_KEYTYPE_SOUND_DOWN
    private static let mute = 7                               // NX_KEYTYPE_MUTE
    private static let brightnessUp = 2                       // NX_KEYTYPE_BRIGHTNESS_UP
    private static let brightnessDown = 3                     // NX_KEYTYPE_BRIGHTNESS_DOWN

    var isRunning: Bool { tap != nil }

    /// Starts the tap. Returns false if macOS refused (no Accessibility
    /// permission yet).
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard AXIsProcessTrusted() else { return false }
        let mask = CGEventMask(1) << CGEventMask(Self.systemDefinedType)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let handler = Unmanaged<SystemKeyHandler>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated { handler.handle(type: type, event: event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.app.error("System keys: could not create the event tap")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        Log.app.info("System keys: handled by FOXNOTCH")
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    // MARK: - Keys

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        // The system switches a tap off if it is ever too slow; switch it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        guard type.rawValue == Self.systemDefinedType,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == Self.auxControlButtonsSubtype
        else { return pass }

        let key = (nsEvent.data1 & 0xFFFF_0000) >> 16
        let isVolumeKey = key == Self.soundUp || key == Self.soundDown || key == Self.mute
        let isBrightnessKey = key == Self.brightnessUp || key == Self.brightnessDown
        guard (isVolumeKey && handlesVolume) || (isBrightnessKey && handlesBrightness) else { return pass }

        let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Option alone opens Sound / Displays settings: leave that to macOS.
        if flags.contains(.option), !flags.contains(.shift) { return pass }
        let steps: Double = flags.contains(.option) && flags.contains(.shift) ? 64 : 16
        let isDown = (nsEvent.data1 & 0xFF00) >> 8 == 0x0A

        if isVolumeKey {
            guard let output = OutputVolume.current(), output.canSetVolume else { return pass }
            // Key-up: consumed too, so macOS sees neither half of the press.
            guard isDown else { return nil }
            let applied: Bool
            switch key {
            case Self.mute:
                applied = output.setMuted(!output.isMuted)
            case Self.soundUp:
                let target = min(1, ((Double(output.volume) * steps).rounded() + 1) / steps)
                applied = output.setVolume(Float(target)) && (output.isMuted ? output.setMuted(false) : true)
            default:
                let target = max(0, ((Double(output.volume) * steps).rounded() - 1) / steps)
                applied = output.setVolume(Float(target))
            }
            guard applied else { return pass }
            onVolume?()
            return nil
        }

        // Brightness.
        guard let current = DisplayBrightness.get() else { return pass }
        guard isDown else { return nil }
        let delta: Double = key == Self.brightnessUp ? 1 : -1
        let target = min(1, max(0, ((current * steps).rounded() + delta) / steps))
        guard DisplayBrightness.set(target) else { return pass }
        onBrightness?()
        return nil
    }
}

/// The default output device's volume, through Core Audio.
private struct OutputVolume {
    let device: AudioObjectID

    private static var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )
    private static var muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    static func current() -> OutputVolume? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown
        else { return nil }
        return OutputVolume(device: id)
    }

    var canSetVolume: Bool {
        var address = Self.volumeAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    var volume: Float {
        var address = Self.volumeAddress
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return value
    }

    var isMuted: Bool {
        var address = Self.muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return value != 0
    }

    func setVolume(_ value: Float) -> Bool {
        var address = Self.volumeAddress
        var v = Float32(value)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    func setMuted(_ muted: Bool) -> Bool {
        var address = Self.muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var v = UInt32(muted ? 1 : 0)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }
}

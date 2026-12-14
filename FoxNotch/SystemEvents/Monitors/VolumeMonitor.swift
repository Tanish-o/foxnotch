import AudioToolbox
import CoreAudio
import Foundation

/// Output volume and mute, from Core Audio (public, no permission).
///
/// Listens to the default output device's main volume and mute properties,
/// and follows the default device when it changes (e.g. AirPods connect).
/// Event-driven: nothing runs until the volume actually changes. Changes
/// from any source count (keys, Control Center, an app).
///
/// Limitation: macOS still shows its own volume indicator; hiding it would
/// need intercepting the media keys, which FOXNOTCH doesn't do.
@MainActor
final class VolumeMonitor: SystemEventMonitor {
    let kind = SystemEventKind.volume

    private var emit: ((SystemEvent) -> Void)?
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var lastVolume: Float?
    private var lastMuted: Bool?
    private var lastMutedShown: Bool?

    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    private var muteListener: AudioObjectPropertyListenerBlock?

    private static var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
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

    func start(emit: @escaping (SystemEvent) -> Void) {
        self.emit = emit
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.attachToDefaultDevice() }
        }
        defaultDeviceListener = listener
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, listener
        )
        attachToDefaultDevice()
    }

    func stop() {
        detach()
        if let listener = defaultDeviceListener {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, listener
            )
        }
        defaultDeviceListener = nil
        emit = nil
    }

    // MARK: - Device

    private func attachToDefaultDevice() {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, 0, nil, &size, &id
        )
        guard status == noErr, id != device else { return }
        detach()
        device = id
        // Remember the current values so switching devices isn't shown as a
        // volume change.
        lastVolume = readVolume()
        lastMuted = readMuted()

        let volume: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        if AudioObjectHasProperty(device, &Self.volumeAddress) {
            AudioObjectAddPropertyListenerBlock(device, &Self.volumeAddress, .main, volume)
            volumeListener = volume
        }
        let mute: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        if AudioObjectHasProperty(device, &Self.muteAddress) {
            AudioObjectAddPropertyListenerBlock(device, &Self.muteAddress, .main, mute)
            muteListener = mute
        }
    }

    private func detach() {
        guard device != kAudioObjectUnknown else { return }
        if let volumeListener {
            AudioObjectRemovePropertyListenerBlock(device, &Self.volumeAddress, .main, volumeListener)
        }
        if let muteListener {
            AudioObjectRemovePropertyListenerBlock(device, &Self.muteAddress, .main, muteListener)
        }
        volumeListener = nil
        muteListener = nil
        device = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Values

    /// The device's real output volume, 0...1. Uses the main (virtual)
    /// volume macOS itself shows; falls back to the average of the channel
    /// volumes for devices without one. Nil when the device has no software
    /// volume at all (some HDMI / USB outputs): then no level is shown.
    private func readVolume() -> Float? {
        if let main = scalar(&Self.volumeAddress) { return main }
        var channels: [Float] = []
        for channel: UInt32 in [1, 2] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            if let value = scalar(&address) { channels.append(value) }
        }
        guard !channels.isEmpty else { return nil }
        return channels.reduce(0, +) / Float(channels.count)
    }

    private func scalar(_ address: inout AudioObjectPropertyAddress) -> Float? {
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func readMuted() -> Bool? {
        guard AudioObjectHasProperty(device, &Self.muteAddress) else { return nil }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &Self.muteAddress, 0, nil, &size, &value) == noErr else { return nil }
        return value != 0
    }

    /// Shows the current volume even if it didn't change, e.g. pressing
    /// volume up at 100% while FOXNOTCH handles the volume keys.
    func showCurrent() {
        changed(force: true)
    }

    private func changed(force: Bool = false) {
        guard let emit else { return }
        let volume = readVolume()
        let muted = readMuted() ?? false
        // Core Audio often reports the same value twice (per channel).
        guard force || volume != lastVolume || muted != lastMuted else { return }
        let change: SystemEvent.Change?
        if let wasMuted = lastMuted, muted != wasMuted {
            change = muted ? .muted : .unmuted
        } else if let volume, let before = lastVolume, abs(volume - before) > 0.001 {
            change = volume > before ? .volumeUp : .volumeDown
        } else {
            change = nil
        }
        lastVolume = volume
        lastMuted = muted

        // Without a readable level there's nothing true to show except mute.
        guard force || volume != nil || muted != (lastMutedShown ?? muted) || muted else { return }
        lastMutedShown = muted
        let level = volume.map(Double.init)
        let percent = level.map { Int(($0 * 100).rounded()) }
        let silent = muted || level == 0
        emit(SystemEvent(
            kind: .volume,
            key: "volume",
            priority: .level,
            symbol: silent ? "speaker.slash.fill" : "speaker.wave.3.fill",
            symbolValue: silent ? nil : level,
            title: "Volume",
            trailing: muted ? "Muted" : percent.map { "\($0)%" },
            level: level,
            levelDimmed: muted,
            animation: .none,
            duration: 1.6,
            isTransient: true,
            change: change
        ))
    }
}

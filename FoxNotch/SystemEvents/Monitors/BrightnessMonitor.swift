import AppKit
import IOKit

/// Built-in display brightness.
///
/// What macOS offers on Apple silicon, measured on a MacBook Pro M4:
/// - No public API reports the brightness *slider* value, and none notifies
///   about changes. The documented reader, `IODisplayGetFloatParameter`,
///   returns kIOReturnUnsupported. The slider value is only available
///   through private frameworks (DisplayServices, CoreDisplay), which
///   FOXNOTCH doesn't use.
/// - The backlight's `IODisplayParameters › brightness` is a fixed snapshot
///   (always 32768 / 65536, i.e. 50%). Reading it was the cause of the
///   "always 50%" bug.
/// - The built-in display's framebuffer publishes its *live* light output
///   in the I/O Registry: `IOMFBBrightnessLevel` (nits, 16.16 fixed point)
///   next to `BLNitsCap` (the panel's maximum standard brightness, 600 nits
///   on the 14" M4). Reading registry properties uses the public
///   `IORegistryEntryCreateCFProperty`; the keys themselves are
///   undocumented, so if a future macOS removes them, the banner simply
///   doesn't appear.
///
/// The banner's percentage is derived from that measured light output. The
/// macOS slider is perceptual: measured on the M4, light output follows
/// roughly the square of the slider position (289 of 600 nits = 0.48 with
/// the slider at ~0.69; one key step lower predicted 229 nits, measured
/// ~240). So the percentage shown is sqrt(nits / max), which tracks the
/// slider closely; 0% and 100% are exact. It is derived from a real
/// reading, never counted or assumed.
///
/// Trigger: the brightness keys, observed (not intercepted) as
/// system-defined events. Control Center slider and automatic brightness
/// changes aren't shown. macOS still shows its own indicator.
@MainActor
final class BrightnessMonitor: SystemEventMonitor {
    let kind = SystemEventKind.brightness

    private var emit: ((SystemEvent) -> Void)?
    private var monitors: [Any] = []
    private var readTask: Task<Void, Never>?
    private var lastFraction: Double?

    // From IOKit/hidsystem/ev_keymap.h.
    private static let auxControlButtonsSubtype: Int16 = 8   // NX_SUBTYPE_AUX_CONTROL_BUTTONS
    private static let brightnessUp = 2                       // NX_KEYTYPE_BRIGHTNESS_UP
    private static let brightnessDown = 3                     // NX_KEYTYPE_BRIGHTNESS_DOWN
    private static let keyDown = 0x0A

    func start(emit: @escaping (SystemEvent) -> Void) {
        self.emit = emit
        lastFraction = Self.readBrightness()?.fraction
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .systemDefined, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
    }

    /// Shows the current brightness, e.g. after FOXNOTCH handled a
    /// brightness key itself (then no key event reaches the monitors).
    func showCurrent() {
        scheduleReads()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        readTask?.cancel()
        emit = nil
    }

    private func handle(_ event: NSEvent) {
        guard event.subtype.rawValue == Self.auxControlButtonsSubtype else { return }
        let key = (event.data1 & 0xFFFF_0000) >> 16
        let state = (event.data1 & 0xFF00) >> 8
        guard key == Self.brightnessUp || key == Self.brightnessDown, state == Self.keyDown else { return }

        scheduleReads()
    }

    private func scheduleReads() {
        // The panel ramps to the new level over about half a second; show
        // right away, then follow the ramp (updates the same banner).
        readTask?.cancel()
        readTask = Task { @MainActor [weak self] in
            var first = true
            for delay in [0.08, 0.2, 0.3, 0.5] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.report(force: first)
                first = false
            }
        }
    }

    /// - Parameter force: show even if the value didn't change (pressing
    ///   up at full brightness still shows the level).
    private func report(force: Bool) {
        guard let emit, let reading = Self.readBrightness() else { return }
        guard force || reading.fraction != lastFraction else { return }
        lastFraction = reading.fraction
        emit(SystemEvent(
            kind: .brightness,
            key: "brightness",
            priority: .level,
            symbol: reading.fraction < 0.4 ? "sun.min.fill" : "sun.max.fill",
            title: "Brightness",
            trailing: "\(Int((reading.fraction * 100).rounded()))%",
            level: reading.fraction,
            animation: .none,
            duration: 1.6,
            isTransient: true,
            // Ramp re-reads only refresh a brightness banner that is still
            // showing; they never bring it back over a newer event.
            isFollowUp: !force,
            change: .brightness(reading.fraction)
        ))
    }

    struct Reading: Equatable {
        /// Current light output of the built-in panel.
        var nits: Double
        /// Brightness on the slider's perceptual scale, 0...1:
        /// sqrt(nits / maximum standard brightness).
        var fraction: Double
    }

    /// The built-in display's live luminance, or nil if it isn't available
    /// (lid closed, no built-in display, keys missing on this macOS).
    static func readBrightness() -> Reading? {
        // Exact slider value when DisplayServices is available (the
        // maintainer-approved private-API exception, see DisplayBrightness).
        if let exact = DisplayBrightness.get() {
            return Reading(nits: registryNits() ?? 0, fraction: exact)
        }
        return registryReading()
    }

    private static func registryNits() -> Double? {
        registryReading()?.nits
    }

    private static func registryReading() -> Reading? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            // Only the built-in panel's framebuffer has a backlight cap.
            guard let cap = number(service, "BLNitsCap"), cap > 0,
                  let level = number(service, "IOMFBBrightnessLevel")
            else { continue }
            let nits = level / 65536
            let maximum = cap / 65536
            let lightOutput = min(1, max(0, nits / maximum))
            return Reading(nits: nits, fraction: lightOutput.squareRoot())
        }
        return nil
    }

    private static func number(_ service: io_object_t, _ key: String) -> Double? {
        (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber)?.doubleValue
    }
}

import AppKit
import CoreGraphics

/// Built-in display brightness through Apple's private DisplayServices
/// framework.
///
/// **The project's one private-API exception** (maintainer-approved
/// 2026-12-13). On Apple silicon there is no public way to *set* the
/// brightness, and FOXNOTCH must set it to handle the brightness keys itself
/// (which is the only way macOS doesn't show its own Display indicator).
///
/// Loaded at runtime with `dlopen`/`dlsym`, never linked: if a future macOS
/// removes or changes these functions, `isAvailable` is false and the
/// brightness keys are simply left to macOS as usual. Nothing else in
/// FOXNOTCH uses private APIs.
enum DisplayBrightness {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let functions: (get: GetBrightness, set: SetBrightness)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let get = dlsym(handle, "DisplayServicesGetBrightness"),
              let set = dlsym(handle, "DisplayServicesSetBrightness")
        else { return nil }
        return (unsafeBitCast(get, to: GetBrightness.self), unsafeBitCast(set, to: SetBrightness.self))
    }()

    static var isAvailable: Bool { functions != nil }

    /// The built-in display, if it is on (lid open).
    static var builtInDisplay: CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// The brightness slider value of the built-in display, 0...1.
    static func get() -> Double? {
        guard let functions, let display = builtInDisplay else { return nil }
        var value: Float = 0
        guard functions.get(display, &value) == 0 else { return nil }
        return Double(min(1, max(0, value)))
    }

    /// Sets the built-in display's brightness, 0...1. Returns false if it
    /// couldn't (then the caller leaves the key to macOS).
    @discardableResult
    static func set(_ value: Double) -> Bool {
        guard let functions, let display = builtInDisplay else { return false }
        return functions.set(display, Float(min(1, max(0, value)))) == 0
    }
}

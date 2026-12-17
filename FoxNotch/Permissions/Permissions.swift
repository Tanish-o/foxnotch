import AppKit
import CoreBluetooth
import CoreLocation
import EventKit

/// One place for every macOS permission FOXNOTCH uses, so Settings can show
/// their status and features can send users to the right pane.
@MainActor
enum Permissions {
    enum Status: Equatable {
        case granted, denied, notDetermined, limited
        var title: String {
            switch self {
            case .granted: "Allowed"
            case .denied: "Not allowed"
            case .notDetermined: "Not requested yet"
            case .limited: "Limited"
            }
        }
    }

    // MARK: Calendar

    static var calendar: Status {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .writeOnly: .limited
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    static func requestCalendar() async -> Bool {
        do {
            return try await EKEventStore().requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    static func openCalendarSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
    }

    // MARK: Accessibility (handling the volume keys)

    /// macOS can't tell "not asked" from "said no" for Accessibility, so
    /// once FOXNOTCH has asked (or the user has been through the welcome's
    /// permission step) a missing grant reads as not allowed.
    static var accessibility: Status {
        if AXIsProcessTrusted() { return .granted }
        return UserDefaults.standard.bool(forKey: accessibilityAskedKey) ? .denied : .notDetermined
    }

    static let accessibilityAskedKey = "askedAccessibilityForVolumeKeys"

    /// While the welcome is open no permission prompt appears on its own:
    /// the welcome explains each permission first and asks only when the
    /// user presses its button.
    static var defersAutomaticPrompts = false

    /// The Accessibility button: shows macOS's prompt the first time only;
    /// after that (asked, or said no) it opens System Settings instead, so
    /// the user is never prompted again and again.
    static func requestOrOpenAccessibility() {
        if AXIsProcessTrusted() || UserDefaults.standard.bool(forKey: accessibilityAskedKey) {
            openAccessibilitySettings()
        } else {
            UserDefaults.standard.set(true, forKey: accessibilityAskedKey)
            requestAccessibility()
        }
    }

    /// Shows macOS's Accessibility prompt.
    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Prompts at most once per install; afterwards the Settings button does.
    static func requestAccessibilityOnce() {
        guard !defersAutomaticPrompts, !AXIsProcessTrusted(),
              !UserDefaults.standard.bool(forKey: accessibilityAskedKey) else { return }
        UserDefaults.standard.set(true, forKey: accessibilityAskedKey)
        requestAccessibility()
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    // MARK: Bluetooth (device connect / disconnect events)

    static var bluetooth: Status {
        switch CBManager.authorization {
        case .allowedAlways: .granted
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    static func openBluetoothSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
    }

    // MARK: Location (only to read the Wi-Fi network name)

    /// macOS reveals the Wi-Fi network name only to apps with Location
    /// access. FOXNOTCH never uses the location itself, and only asks when
    /// the user presses the button in Settings.
    static var location: Status {
        switch CLLocationManager().authorizationStatus {
        case .authorizedAlways, .authorized: .granted
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    private static let locationManager = CLLocationManager()

    static func requestLocation() {
        NSApp.activate()
        locationManager.requestWhenInUseAuthorization()
    }

    static func openLocationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    }

    // MARK: Automation (controlling Music and Spotify)

    static func openAutomationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}

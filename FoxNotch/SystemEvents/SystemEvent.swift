import SwiftUI

/// The kinds of Mac events FOXNOTCH can show. Each has its own monitor and
/// its own on/off setting.
enum SystemEventKind: String, CaseIterable, Identifiable {
    case volume, brightness, power, battery, wifi, bluetooth

    var id: String { rawValue }

    var title: String {
        switch self {
        case .volume: "Volume"
        case .brightness: "Display brightness"
        case .power: "Power adapter and charging"
        case .battery: "Low battery warnings"
        case .wifi: "Wi-Fi"
        case .bluetooth: "Bluetooth devices"
        }
    }

    var symbolName: String {
        switch self {
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .power: "powerplug.fill"
        case .battery: "battery.25percent"
        case .wifi: "wifi"
        case .bluetooth: "dot.radiowaves.left.and.right"
        }
    }
}

/// Which events win when several arrive together. Higher interrupts lower.
enum SystemEventPriority: Int, Comparable {
    case level = 40          // volume, brightness
    case connection = 60     // Wi-Fi, Bluetooth
    case power = 80          // adapter, charging
    case lowBattery = 90     // 20%
    case criticalBattery = 100  // 10%, 5%

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One thing that happened, ready to show. Monitors create these; the
/// `SystemEventManager` decides whether and when they appear.
struct SystemEvent: Equatable {
    enum Tone: Equatable {
        /// FOXNOTCH purple.
        case normal
        /// Power connected / charging.
        case positive
        /// Low battery.
        case warning
        /// Critically low battery.
        case critical
    }

    enum Animation: Equatable {
        case none
        /// A single bounce as it appears.
        case bounce
        /// Wi-Fi bars filling in, for connecting.
        case connecting
        /// Repeating pulse, for critical warnings.
        case pulse
    }

    /// What changed, in plain terms, for listeners other than the banner
    /// (FOX Companion reacts to these). `nil` when nothing changed, e.g. a
    /// volume key pressed at full volume.
    enum Change: Equatable {
        case lowBattery(percent: Int)
        case criticalBattery(percent: Int)
        case chargerConnected(percent: Int)
        case chargerDisconnected(percent: Int)
        case fullyCharged
        case deviceConnected(name: String)
        case deviceDisconnected(name: String)
        case volumeUp, volumeDown, muted, unmuted
        /// New brightness, 0...1.
        case brightness(Double)
    }

    var kind: SystemEventKind
    /// Events with the same key update one another instead of queueing
    /// (one volume indicator, one per Bluetooth device…).
    var key: String
    var priority: SystemEventPriority
    var symbol: String
    /// For symbols with variable fill (speaker waves, Wi-Fi bars), 0...1.
    var symbolValue: Double?
    var title: String
    var subtitle: String?
    /// Short value on the right, e.g. "62%".
    var trailing: String?
    /// Shows a level bar, 0...1.
    var level: Double?
    /// Shows the level bar faded (e.g. muted volume keeps its level).
    var levelDimmed = false
    var tone: Tone = .normal
    var animation: Animation = .bounce
    /// Seconds it stays after the last update.
    var duration: TimeInterval
    /// Momentary (volume, brightness): dropped rather than queued.
    var isTransient = false
    /// A later reading for an event already shown (brightness ramp): only
    /// refreshes it if it is still on screen.
    var isFollowUp = false
    var change: Change?
}

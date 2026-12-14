import Foundation

// Values read by the shared metric collectors (Metrics/Collectors), used by
// System Stats and the home screen widgets. Every field is optional or
// carries a reason: a metric macOS doesn't expose through a supported
// interface is reported as unavailable, never estimated or invented.

struct CPUStats: Equatable {
    /// Fractions 0...1 of all cores' time since the previous reading.
    var user: Double
    var system: Double
    var idle: Double
    /// Busy fraction 0...1 of each logical core, in kernel order.
    var cores: [Double]
    /// 1, 5 and 15 minute load averages.
    var loadAverage: [Double]?

    var total: Double { user + system }
}

/// Core layout of the chip, from `hw.perflevel*` sysctls.
struct CPUInfo: Equatable {
    var performanceCores: Int?
    var efficiencyCores: Int?
    var logicalCores: Int
}

struct ProcessUsage: Equatable, Identifiable {
    var id: pid_t { pid }
    var pid: pid_t
    var name: String
    /// CPU time used per second of wall time: 1.0 is one full core, as in
    /// Activity Monitor's "% CPU" column (which can exceed 100%).
    var cpu: Double
}

struct ProcessStats: Equatable {
    /// All processes on the Mac.
    var processCount: Int
    /// Highest CPU users among the processes FOXNOTCH may read (yours).
    var top: [ProcessUsage]
    /// Processes owned by other users (root, system daemons): macOS only
    /// reveals their CPU time to administrator tools, so they're left out.
    var unreadableCount: Int
}

struct GPUStats: Equatable {
    var model: String?
    var coreCount: Int?
    /// Fractions 0...1 as published by the GPU driver in the I/O Registry.
    var device: Double?
    var renderer: Double?
    var tiler: Double?
    /// Unified memory the GPU driver has allocated / is using, in bytes.
    var allocatedMemory: UInt64?
    var inUseMemory: UInt64?
}

enum MemoryPressure: Equatable {
    case normal, warning, critical
}

struct MemoryStats: Equatable {
    var total: UInt64
    /// "App Memory" in Activity Monitor terms.
    var app: UInt64
    var wired: UInt64
    var compressed: UInt64
    /// File cache macOS can drop at any time.
    var cached: UInt64
    var free: UInt64
    var pressure: MemoryPressure?
    var swapTotal: UInt64?
    var swapUsed: UInt64?

    /// "Memory Used" in Activity Monitor terms.
    var used: UInt64 { app + wired + compressed }
    var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }
}

/// macOS's own thermal pressure level (ProcessInfo.thermalState).
enum ThermalPressure: Equatable {
    case nominal, fair, serious, critical
}

struct ThermalStats: Equatable {
    var pressure: ThermalPressure
    /// Battery pack temperature in °C, from the battery's I/O Registry entry.
    var batteryTemperature: Double?
}

struct PowerStats: Equatable {
    var hasBattery: Bool
    var percent: Int?
    var onAdapter: Bool
    var isCharging: Bool
    var isCharged: Bool
    /// macOS's estimates, in seconds; nil while macOS is still calculating.
    var timeToEmpty: TimeInterval?
    var timeToFull: TimeInterval?
    /// "Good", "Fair", "Poor"... as macOS reports it.
    var condition: String?
    /// Full charge capacity relative to design capacity, capped at 100 as
    /// macOS shows it.
    var maxCapacityPercent: Int?
    var cycleCount: Int?
    var adapterName: String?
    /// The adapter's rating, not what it is delivering.
    var adapterRatedWatts: Int?
    /// Power flowing in from the adapter right now (power controller
    /// telemetry). Nil when not on an adapter or not reported.
    var adapterInputWatts: Double?
    /// Power the whole Mac is drawing right now (power controller
    /// telemetry, "system load").
    var systemWatts: Double?
    /// Battery voltage × current: positive while charging, negative while
    /// discharging.
    var batteryWatts: Double?
}

struct WiFiStats: Equatable {
    var interfaceName: String?
    var poweredOn: Bool
    /// Nil when macOS withholds it (Location access not granted) or when
    /// not connected.
    var ssid: String?
    var rssi: Int?
    var noise: Int?
    /// Mbit/s.
    var transmitRate: Double?
    var channel: Int?
}

struct NetworkInterfaceInfo: Equatable, Identifiable, Hashable {
    var id: String { bsdName }
    var bsdName: String
    var displayName: String
}

struct NetworkStats: Equatable {
    var interfaces: [NetworkInterfaceInfo]
    /// The interface the numbers below are for.
    var interface: NetworkInterfaceInfo?
    /// The interface macOS routes traffic through by default.
    var primaryInterface: String?
    /// Bytes per second since the previous reading; nil on the first one.
    var downloadRate: Double?
    var uploadRate: Double?
    /// Bytes through the interface since it came up (usually since the Mac
    /// started).
    var totalDownloaded: UInt64
    var totalUploaded: UInt64
    var wifi: WiFiStats?
}

struct StorageStats: Equatable {
    var volumeName: String?
    var total: Int64
    /// Space available for important files (includes purgeable space macOS
    /// can free, as Finder shows it).
    var available: Int64

    var used: Int64 { max(0, total - available) }
    var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }
}

/// Fans. Neither speed nor control is available through public macOS
/// interfaces on Apple silicon (see TECHNICAL_NOTES › System Stats).
struct FanStats: Equatable {
    var unavailableReason: String
}

struct SystemStatsSnapshot {
    var date: Date
    var cpu: CPUStats?
    var cpuInfo: CPUInfo
    var processes: ProcessStats?
    var gpu: GPUStats?
    var memory: MemoryStats?
    var thermal: ThermalStats
    var fans: FanStats
    var power: PowerStats?
    var network: NetworkStats?
    var storage: StorageStats?
}

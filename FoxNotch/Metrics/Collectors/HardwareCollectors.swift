import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Memory from `host_statistics64` (public Mach API), swap and pressure
/// from public sysctls. Categories follow Activity Monitor: Memory Used =
/// App Memory + Wired + Compressed.
final class MemoryCollector {
    func sample() -> MemoryStats? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let page = UInt64(vm_kernel_page_size)
        let purgeable = UInt64(stats.purgeable_count)
        let anonymous = UInt64(stats.internal_page_count)
        let app = (anonymous > purgeable ? anonymous - purgeable : 0) * page

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let hasSwap = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0

        let pressure: MemoryPressure? = switch SysctlReader.int("kern.memorystatus_vm_pressure_level") {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: nil
        }

        return MemoryStats(
            total: ProcessInfo.processInfo.physicalMemory,
            app: app,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            cached: (UInt64(stats.external_page_count) + purgeable) * page,
            free: UInt64(stats.free_count) * page,
            pressure: pressure,
            swapTotal: hasSwap ? swap.xsu_total : nil,
            swapUsed: hasSwap ? swap.xsu_used : nil
        )
    }
}

/// GPU utilisation as the GPU driver publishes it in the I/O Registry
/// (`IOAccelerator` › `PerformanceStatistics`, read with public IOKit
/// calls; the same figures Activity Monitor's GPU History shows). No GPU
/// temperature or clock is published there.
final class GPUCollector {
    func sample() -> GPUStats? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let stats = IORegistry.property(service, "PerformanceStatistics") as? [String: Any] else { continue }

            func fraction(_ key: String) -> Double? {
                (stats[key] as? NSNumber).map { min(1, max(0, $0.doubleValue / 100)) }
            }
            func bytes(_ key: String) -> UInt64? {
                (stats[key] as? NSNumber)?.uint64Value
            }
            let model: String? = switch IORegistry.property(service, "model") {
            case let string as String: string
            case let data as Data: String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            default: nil
            }
            return GPUStats(
                model: model,
                coreCount: (IORegistry.property(service, "gpu-core-count") as? NSNumber)?.intValue,
                device: fraction("Device Utilization %"),
                renderer: fraction("Renderer Utilization %"),
                tiler: fraction("Tiler Utilization %"),
                allocatedMemory: bytes("Alloc system memory"),
                inUseMemory: bytes("In use system memory")
            )
        }
        return nil
    }
}

/// Thermal pressure from `ProcessInfo.thermalState` (public) and the
/// battery pack's own temperature reading from the I/O Registry.
///
/// CPU and GPU die temperatures are only reachable through the SMC or the
/// private IOHIDEventSystem API; FOXNOTCH uses neither, so they are
/// reported as unavailable.
final class ThermalCollector {
    func sample() -> ThermalStats {
        let pressure: ThermalPressure = switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .nominal
        }
        return ThermalStats(pressure: pressure, batteryTemperature: batteryTemperature())
    }

    private func batteryTemperature() -> Double? {
        // AppleSmartBatteryPack › BatteryData › Temperature, in 1/100 °C.
        // (Older Macs publish "Temperature" on AppleSmartBattery itself.)
        for (className, nested) in [("AppleSmartBatteryPack", true), ("AppleSmartBattery", false)] {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(className))
            guard service != 0 else { continue }
            defer { IOObjectRelease(service) }
            let raw: NSNumber? = nested
                ? (IORegistry.property(service, "BatteryData") as? [String: Any])?["Temperature"] as? NSNumber
                : IORegistry.property(service, "Temperature") as? NSNumber
            if let raw, raw.doubleValue > 0 {
                let celsius = raw.doubleValue / 100
                // Sanity range: anything else is not a real pack reading.
                if (-20...90).contains(celsius) { return celsius }
            }
        }
        return nil
    }
}

/// Battery and power: IOKit power sources (public) for charge, state, time
/// estimates and health; the AppleSmartBattery I/O Registry entry for
/// cycle count, capacity, voltage/current and the power controller's
/// telemetry (adapter input and system load).
final class PowerCollector {
    func sample() -> PowerStats? {
        var stats = PowerStats(hasBattery: false, onAdapter: false, isCharging: false, isCharged: false)

        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in list {
                guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      description[kIOPSIsPresentKey] as? Bool ?? true
                else { continue }
                stats.hasBattery = true
                let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
                let max = description[kIOPSMaxCapacityKey] as? Int ?? 100
                stats.percent = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
                stats.onAdapter = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
                stats.isCharging = description[kIOPSIsChargingKey] as? Bool ?? false
                stats.isCharged = description[kIOPSIsChargedKey] as? Bool ?? false
                // Minutes; -1 while macOS is still calculating, 0 when n/a.
                if let minutes = description[kIOPSTimeToEmptyKey] as? Int, minutes > 0, !stats.onAdapter {
                    stats.timeToEmpty = TimeInterval(minutes * 60)
                }
                if let minutes = description[kIOPSTimeToFullChargeKey] as? Int, minutes > 0, stats.isCharging {
                    stats.timeToFull = TimeInterval(minutes * 60)
                }
                stats.condition = description[kIOPSBatteryHealthKey] as? String
            }
        }

        if let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] {
            stats.onAdapter = stats.onAdapter || !stats.hasBattery
            stats.adapterRatedWatts = adapter[kIOPSPowerAdapterWattsKey] as? Int
            stats.adapterName = (adapter["Name"] as? String)?.trimmingCharacters(in: .whitespaces)
        }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            stats.cycleCount = (IORegistry.property(service, "CycleCount") as? NSNumber)?.intValue
            if let data = IORegistry.property(service, "BatteryData") as? [String: Any],
               let design = (data["DesignCapacity"] as? NSNumber)?.doubleValue, design > 0,
               let nominal = (data["NominalChargeCapacity"] as? NSNumber)?.doubleValue, nominal > 0 {
                stats.maxCapacityPercent = min(100, Int((nominal / design * 100).rounded()))
            }
            if let millivolts = (IORegistry.property(service, "Voltage") as? NSNumber)?.int64Value,
               let milliamps = (IORegistry.property(service, "InstantAmperage") as? NSNumber)?.int64Value
                ?? (IORegistry.property(service, "Amperage") as? NSNumber)?.int64Value {
                stats.batteryWatts = Double(millivolts) * Double(milliamps) / 1_000_000
            }
            if let telemetry = IORegistry.property(service, "PowerTelemetryData") as? [String: Any] {
                // Milliwatts.
                if let input = (telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue, stats.onAdapter {
                    stats.adapterInputWatts = input / 1000
                }
                if let load = (telemetry["SystemLoad"] as? NSNumber)?.doubleValue, load > 0 {
                    stats.systemWatts = load / 1000
                }
            }
        }

        guard stats.hasBattery || stats.adapterRatedWatts != nil || stats.systemWatts != nil else { return nil }
        return stats
    }
}

/// Fan speed and fan control on Apple silicon Macs are only reachable
/// through the System Management Controller, whose interface is private
/// and undocumented; writing to it can override Apple's thermal
/// management. FOXNOTCH therefore neither reads nor controls fans, and
/// says so in the dashboard.
final class FanCollector {
    func sample() -> FanStats {
        FanStats(unavailableReason: "macOS has no public interface for reading fan speed or controlling the fans.")
    }
}

/// Disk space of the startup volume, from public URL resource values.
final class StorageCollector {
    func sample() -> StorageStats? {
        let root = URL(fileURLWithPath: "/")
        guard let values = try? root.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeNameKey,
        ]), let total = values.volumeTotalCapacity
        else { return nil }
        return StorageStats(
            volumeName: values.volumeName,
            total: Int64(total),
            available: values.volumeAvailableCapacityForImportantUsage ?? 0
        )
    }
}

enum IORegistry {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

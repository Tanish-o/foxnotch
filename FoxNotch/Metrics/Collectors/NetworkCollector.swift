import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

/// Network throughput from the kernel's per-interface byte counters
/// (`sysctl` interface MIB, 64-bit counters). Speeds are the difference
/// between two readings divided by the time between them.
///
/// Wi-Fi details come from CoreWLAN. macOS withholds the network name
/// unless FOXNOTCH has Location access; FOXNOTCH never reads saved
/// passwords or other credentials.
final class NetworkCollector {
    private struct Counters {
        var received: UInt64
        var sent: UInt64
        var isUp: Bool
    }

    private var previous: [String: Counters] = [:]
    private var previousTime: TimeInterval = 0
    private var displayNames: [String: String] = [:]
    private var displayNamesLoaded: TimeInterval = 0
    private var store: SCDynamicStore?
    /// Wi-Fi details cost a round trip to the Wi-Fi daemon (~3 ms for the
    /// signal strength), so they're refreshed at most every 5 seconds.
    private var wifiCache: (time: TimeInterval, stats: WiFiStats?)?

    /// - Parameter preferred: BSD name the user picked; nil follows the
    ///   primary interface.
    func sample(preferred: String?) -> NetworkStats? {
        guard let counters = readCounters() else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - previousTime
        let before = previous
        previous = counters
        previousTime = now

        refreshDisplayNamesIfNeeded(now: now)
        let primary = primaryInterface()
        if wifiCache == nil || now - wifiCache!.time >= 5 {
            wifiCache = (now, wifiStats())
        }
        let wifi = wifiCache?.stats

        // Interfaces worth offering: the primary one (a VPN tunnel when one
        // is on), Wi-Fi, and any other up interface System Settings knows
        // (Ethernet, USB...) that carries traffic. Idle Thunderbolt ports,
        // loopback, AirDrop links and macOS's own background tunnels are
        // left out.
        let wifiName = wifi?.interfaceName
        let interfaces = counters
            .filter { name, value in
                if name == primary || name == wifiName { return true }
                return value.isUp && value.received + value.sent > 0
                    && displayNames[name] != nil
                    && !name.hasPrefix("bridge")
            }
            .keys
            .map { NetworkInterfaceInfo(bsdName: $0, displayName: displayName(for: $0)) }
            .sorted { lhs, rhs in
                if lhs.bsdName == primary { return true }
                if rhs.bsdName == primary { return false }
                return lhs.bsdName.localizedStandardCompare(rhs.bsdName) == .orderedAscending
            }

        let chosenName = preferred.flatMap { name in interfaces.contains { $0.bsdName == name } ? name : nil }
            ?? primary
            ?? interfaces.first?.bsdName
        let chosen = chosenName.map { NetworkInterfaceInfo(bsdName: $0, displayName: displayName(for: $0)) }

        var stats = NetworkStats(
            interfaces: interfaces, interface: chosen, primaryInterface: primary,
            totalDownloaded: 0, totalUploaded: 0, wifi: wifi
        )
        if let name = chosenName, let current = counters[name] {
            stats.totalDownloaded = current.received
            stats.totalUploaded = current.sent
            if let old = before[name], elapsed > 0.2 {
                // A counter that went backwards was reset (interface
                // restarted): no rate for this reading.
                stats.downloadRate = current.received >= old.received ? Double(current.received - old.received) / elapsed : nil
                stats.uploadRate = current.sent >= old.sent ? Double(current.sent - old.sent) / elapsed : nil
            }
        }
        return stats
    }

    func reset() {
        previous = [:]
        previousTime = 0
        wifiCache = nil
    }

    /// Per-interface counters from the interface MIB
    /// (`net.link.generic.ifdata`). Unlike NET_RT_IFLIST2 and getifaddrs,
    /// which macOS now truncates to 32 bits (they wrap every 4 GB), it
    /// gives the full 64-bit byte counts, matching `netstat -ib`.
    private func readCounters() -> [String: Counters]? {
        var countMIB: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
        var count: Int32 = 0
        var countSize = MemoryLayout<Int32>.size
        guard sysctl(&countMIB, UInt32(countMIB.count), &count, &countSize, nil, 0) == 0, count > 0 else { return nil }

        var result: [String: Counters] = [:]
        for index in 1...count {
            var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
            var data = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            guard sysctl(&mib, UInt32(mib.count), &data, &size, nil, 0) == 0 else { continue }
            let name = withUnsafeBytes(of: data.ifmd_name) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard !name.isEmpty else { continue }
            result[name] = Counters(
                received: data.ifmd_data.ifi_ibytes,
                sent: data.ifmd_data.ifi_obytes,
                isUp: UInt32(truncatingIfNeeded: data.ifmd_flags) & UInt32(IFF_UP) != 0
            )
        }
        return result
    }

    /// Names as System Settings shows them ("Wi-Fi", "Thunderbolt Bridge").
    /// Interfaces rarely change, so the list is refreshed once a minute.
    private func refreshDisplayNamesIfNeeded(now: TimeInterval) {
        guard displayNames.isEmpty || now - displayNamesLoaded > 60 else { return }
        displayNamesLoaded = now
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return }
        var names: [String: String] = [:]
        for interface in all {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String? else { continue }
            names[bsd] = (SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?) ?? bsd
        }
        displayNames = names
    }

    private func displayName(for bsdName: String) -> String {
        if let name = displayNames[bsdName] { return name }
        if bsdName.hasPrefix("utun") { return "Tunnel (\(bsdName))" }
        return bsdName
    }

    /// The interface macOS routes traffic through by default.
    private func primaryInterface() -> String? {
        if store == nil { store = SCDynamicStoreCreate(nil, "FOXNOTCH System Stats" as CFString, nil, nil) }
        guard let store,
              let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return global["PrimaryInterface"] as? String
    }

    private func wifiStats() -> WiFiStats? {
        guard let interface = CWWiFiClient.shared().interface() else { return nil }
        let poweredOn = interface.powerOn()
        let rssi = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        let rate = interface.transmitRate()
        // RSSI 0 means "not associated".
        let connected = poweredOn && rssi != 0
        return WiFiStats(
            interfaceName: interface.interfaceName,
            poweredOn: poweredOn,
            ssid: connected ? interface.ssid() : nil,
            rssi: connected ? rssi : nil,
            noise: connected && noise != 0 ? noise : nil,
            transmitRate: connected && rate > 0 ? rate : nil,
            channel: connected ? interface.wlanChannel()?.channelNumber : nil
        )
    }
}

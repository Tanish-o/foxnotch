import Darwin
import Foundation

/// CPU usage from the kernel's per-core tick counters
/// (`host_processor_info`, public Mach API). Usage is the difference
/// between two readings, so the first call returns nil.
///
/// Collectors are not thread-safe: each is used only on the System Stats
/// sampling queue.
final class CPUCollector {
    /// Per core: user, system, idle, nice ticks.
    private var previous: [[UInt32]] = []

    let info: CPUInfo = {
        CPUInfo(
            performanceCores: SysctlReader.int("hw.perflevel0.logicalcpu"),
            efficiencyCores: SysctlReader.int("hw.perflevel1.logicalcpu"),
            logicalCores: ProcessInfo.processInfo.activeProcessorCount
        )
    }()

    func sample() -> CPUStats? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info
        else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(bitPattern: info),
                vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            )
        }

        let stride = Int(CPU_STATE_MAX)
        var current: [[UInt32]] = []
        current.reserveCapacity(Int(cpuCount))
        for core in 0..<Int(cpuCount) {
            let base = core * stride
            current.append([
                UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]),
            ])
        }
        let before = previous
        previous = current
        guard before.count == current.count else { return nil }

        var cores: [Double] = []
        var user = 0.0, system = 0.0, idle = 0.0
        for (now, then) in zip(current, before) {
            // Wrapping subtraction: the counters are 32-bit and can roll over.
            let coreUser = Double(now[0] &- then[0]) + Double(now[3] &- then[3])
            let coreSystem = Double(now[1] &- then[1])
            let coreIdle = Double(now[2] &- then[2])
            let coreTotal = coreUser + coreSystem + coreIdle
            cores.append(coreTotal > 0 ? (coreUser + coreSystem) / coreTotal : 0)
            user += coreUser
            system += coreSystem
            idle += coreIdle
        }
        let total = user + system + idle
        guard total > 0 else { return nil }

        var load = [Double](repeating: 0, count: 3)
        let loadAverage = getloadavg(&load, 3) == 3 ? load : nil
        return CPUStats(user: user / total, system: system / total, idle: idle / total, cores: cores, loadAverage: loadAverage)
    }
}

/// Highest CPU users, from `proc_listallpids` and `proc_pid_rusage`
/// (libproc, public). Only processes the user owns can be read; macOS
/// refuses other users' processes (system daemons) to non-admin tools.
/// Names are shown in the dashboard only, never stored or sent anywhere.
final class ProcessCollector {
    /// CPU time in nanoseconds per process at the previous reading.
    private var previous: [pid_t: UInt64] = [:]
    private var previousTime: UInt64 = 0
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    func sample(limit: Int) -> ProcessStats? {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return nil }
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
        guard count > 0 else { return nil }

        let now = mach_absolute_time()
        let elapsed = toNanoseconds(now &- previousTime)
        var times: [pid_t: UInt64] = [:]
        times.reserveCapacity(count)
        var usage: [(pid: pid_t, cpu: Double)] = []
        var unreadable = 0

        for pid in pids.prefix(count) where pid > 0 {
            guard let cpuTime = cpuTime(of: pid) else {
                unreadable += 1
                continue
            }
            times[pid] = cpuTime
            if previousTime != 0, elapsed > 0, let before = previous[pid], cpuTime >= before {
                usage.append((pid, Double(cpuTime - before) / Double(elapsed)))
            }
        }
        let isFirst = previousTime == 0
        previous = times
        previousTime = now
        guard !isFirst else { return ProcessStats(processCount: count, top: [], unreadableCount: unreadable) }

        let top = usage
            .sorted { $0.cpu > $1.cpu }
            .prefix(limit)
            .map { ProcessUsage(pid: $0.pid, name: name(of: $0.pid), cpu: $0.cpu) }
        return ProcessStats(processCount: count, top: Array(top), unreadableCount: unreadable)
    }

    func reset() {
        previous = [:]
        previousTime = 0
    }

    private func cpuTime(of pid: pid_t) -> UInt64? {
        var info = rusage_info_v0()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
            }
        }
        guard result == 0 else { return nil }
        // On Apple silicon these are Mach absolute time units, not ns.
        return toNanoseconds(info.ri_user_time &+ info.ri_system_time)
    }

    private func toNanoseconds(_ ticks: UInt64) -> UInt64 {
        guard timebase.denom != 0 else { return ticks }
        return ticks.multipliedFullWidth(by: UInt64(timebase.numer)).high == 0
            ? ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
            : UInt64(Double(ticks) * Double(timebase.numer) / Double(timebase.denom))
    }

    private func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : "Process \(pid)"
    }
}

enum SysctlReader {
    static func int(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}

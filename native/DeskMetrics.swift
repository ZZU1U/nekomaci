import Darwin
import Foundation

// Nekomaci — native macOS system readings for the Classic Desk layout.
//
// Four small cards show the OS version, data-volume capacity, recent CPU load
// and physical memory in use. Everything is read directly from the kernel:
// no shell commands, no network, no process lists, no identifiers and no
// elevated privileges. A failed or nonsensical probe yields nil, never a guess.
//
// CPU is a delta between two Mach tick snapshots, so the first sample (and the
// first sample after resetCPU()) is nil: there is no interval to measure yet.
// The counters are 32-bit and wrap on a long-running Mac; each field is
// subtracted with wrapping arithmetic, so a wrap is one small delta rather
// than a huge one. Totals are never divided by uptime — only recent ticks are.

struct DeskMetrics: Equatable {
    let cpuPercent: Int?
    let memoryPercent: Int?
    let diskPercent: Int?
    let osVersion: String

    init(cpuPercent: Int? = nil, memoryPercent: Int? = nil,
         diskPercent: Int? = nil, osVersion: String) {
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.diskPercent = diskPercent
        self.osVersion = osVersion
    }
}

/// One HOST_CPU_LOAD_INFO snapshot. The fields are 32-bit and may wrap.
private struct CPUTicks {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32
}

/// Busy share of the interval between two snapshots, rounded to a whole
/// percent. A zero-length interval has no meaningful recent usage: nil.
private func cpuPercent(previous: CPUTicks, current: CPUTicks) -> Int? {
    // Wrapping subtraction keeps a 32-bit counter wrap correct as long as one
    // interval is shorter than 2^32 ticks (many weeks even on a many-core Mac).
    let user = UInt64(current.user &- previous.user)
    let system = UInt64(current.system &- previous.system)
    let nice = UInt64(current.nice &- previous.nice)
    let idle = UInt64(current.idle &- previous.idle)
    let busy = user + system + nice
    let total = busy + idle
    guard total > 0, busy <= total else { return nil }
    return clampedPercent(busy, total)
}

/// Percentage rounded and clamped to 0...100. A zero denominator is an error.
private func clampedPercent(_ numerator: UInt64, _ denominator: UInt64) -> Int? {
    guard denominator > 0 else { return nil }
    let ratio = Double(numerator) / Double(denominator) * 100
    guard ratio.isFinite else { return nil }
    return Int(min(100, max(0, ratio)).rounded())
}

struct DeskMetricsSampler {
    private var previousTicks: CPUTicks?

    init() {}

    /// Cheap, synchronous readings. Called from the main actor's 15-second
    /// timer only while the Classic Desk is shown; this type owns no timer.
    mutating func sample() -> DeskMetrics {
        DeskMetrics(cpuPercent: sampleCPUPercent(),
                    memoryPercent: Self.memoryPercent(),
                    diskPercent: Self.diskPercent(),
                    osVersion: Self.osVersion())
    }

    /// Forget the CPU baseline, e.g. when the desk is hidden. The next sample's
    /// CPU reading is nil instead of measuring the whole hidden interval.
    mutating func resetCPU() {
        previousTicks = nil
    }

    private mutating func sampleCPUPercent() -> Int? {
        guard let current = Self.readCPUTicks() else { return nil }
        defer { previousTicks = current }
        guard let previous = previousTicks else { return nil }
        return cpuPercent(previous: previous, current: current)
    }

    private static func readCPUTicks() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { buffer in
                host_statistics(host, HOST_CPU_LOAD_INFO, buffer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1,
                        idle: info.cpu_ticks.2, nice: info.cpu_ticks.3)
    }

    /// Physical memory committed as active + wired + compressor pages. Free,
    /// inactive, speculative and purgeable pages are reclaimable and excluded.
    /// This is a committed-memory measure, not Activity Monitor's "Memory Used".
    private static func memoryPercent() -> Int? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS,
              pageSize > 0, pageSize <= 1024 * 1024 else { return nil }

        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { buffer in
                host_statistics64(host, HOST_VM_INFO64, buffer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let pages = UInt64(info.active_count) + UInt64(info.wire_count)
            + UInt64(info.compressor_page_count)
        let (used, overflow) = pages.multipliedReportingOverflow(by: UInt64(pageSize))
        guard !overflow, used > 0 else { return nil }
        let total = ProcessInfo.processInfo.physicalMemory
        guard total > 0 else { return nil }
        return clampedPercent(used, total)
    }

    /// Capacity of the data volume, falling back to the root volume. Mirrors
    /// the existing `df` probe: used = blocks - free, and the denominator is
    /// used + available (reserved blocks stay out of the percentage).
    private static func diskPercent() -> Int? {
        for path in ["/System/Volumes/Data", "/"] {
            var stats = statfs()
            guard statfs(path, &stats) == 0 else { continue }
            guard stats.f_bsize > 0, stats.f_blocks > 0,
                  stats.f_bfree <= stats.f_blocks else { continue }
            let used = stats.f_blocks - stats.f_bfree
            let (total, overflow) = used.addingReportingOverflow(stats.f_bavail)
            guard !overflow, total > 0 else { continue }
            if let percent = clampedPercent(used, total) { return percent }
        }
        return nil
    }

    private static func osVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard version.majorVersion > 0 else { return "unknown" }
        // Match sw_vers ProductVersion, which omits a zero patch component.
        return version.patchVersion > 0
            ? "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            : "\(version.majorVersion).\(version.minorVersion)"
    }
}

/// Deterministic self-check for this module, intended for the local smoke test.
/// Returns human-readable problems; an empty list means the module behaved.
/// It never sleeps, and its only I/O is one cheap in-process sample.
func deskMetricsVerificationFailures() -> [String] {
    var problems: [String] = []

    // A 32-bit tick wrap must read as one short interval, not a huge one.
    let wrapped = cpuPercent(
        previous: CPUTicks(user: 0xFFFF_FFF0, system: 0, idle: 0xFFFF_FF00, nice: 0),
        current: CPUTicks(user: 0x10, system: 0, idle: 0x100, nice: 0))
    if wrapped != 6 {
        problems.append("A wrapped CPU tick delta produced \(wrapped.map(String.init) ?? "nil"), expected 6.")
    }

    // An unchanged snapshot is no recent usage, not an idle or a busy guess.
    let unchanged = CPUTicks(user: 7, system: 8, idle: 9, nice: 10)
    if cpuPercent(previous: unchanged, current: unchanged) != nil {
        problems.append("An unchanged CPU tick snapshot was counted as recent usage.")
    }

    let half = cpuPercent(previous: CPUTicks(user: 0, system: 0, idle: 0, nice: 0),
                          current: CPUTicks(user: 50, system: 0, idle: 50, nice: 0))
    if half != 50 {
        problems.append("CPU ticks produced \(half.map(String.init) ?? "nil"), expected 50.")
    }

    if clampedPercent(0, 0) != nil {
        problems.append("A zero capacity denominator produced a percentage.")
    }
    if clampedPercent(1, 2) != 50 {
        problems.append("Half capacity did not round to 50 percent.")
    }
    if clampedPercent(3, 2) != 100 {
        problems.append("Over-capacity did not clamp to 100 percent.")
    }
    if clampedPercent(0, 5) != 0 {
        problems.append("An empty reading did not clamp to 0 percent.")
    }

    var sampler = DeskMetricsSampler()
    let first = sampler.sample()
    if first.cpuPercent != nil {
        problems.append("The first CPU sample was not nil; no tick interval exists yet.")
    }
    if first.osVersion.isEmpty {
        problems.append("The OS version string was empty.")
    }
    for (name, value) in [("CPU", first.cpuPercent), ("memory", first.memoryPercent),
                          ("disk", first.diskPercent)] {
        if let value, !(0...100).contains(value) {
            problems.append("The \(name) reading \(value) was outside 0...100.")
        }
    }
    sampler.resetCPU()
    if sampler.sample().cpuPercent != nil {
        problems.append("The CPU reading was not nil after resetCPU().")
    }
    return problems
}

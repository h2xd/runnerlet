import Foundation
import RunnerWire
import Synchronization

/// The counters of the macOS kernel.
struct KernelCounters: MacCounters {
    /// The CPU counters since the Mac started, added up over all cores. They
    /// are 32 bits wide and start over at zero.
    struct RawTicks: Sendable {
        var user: UInt32
        var system: UInt32
        var idle: UInt32
        var nice: UInt32
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private let unwrapped: Unwrapped

    init(ticks: @escaping @Sendable () throws -> RawTicks = KernelCounters.kernelTicks) {
        unwrapped = Unwrapped(read: ticks)
    }

    func memory() throws -> MacMemory {
        let level = try Self.sysctl("kern.memorystatus_vm_pressure_level", Int32(0))
        let free = try Self.sysctl("kern.memorystatus_level", Int32(0))
        let swap = try Self.sysctl("vm.swapusage", xsw_usage())
        return MacMemory(pressure: try Self.pressure(level), freePercent: Double(free), swapUsedBytes: Int64(swap.xsu_used))
    }

    /// Stays right across the wrap of the kernel's counters, as long as it is
    /// read more often than they wrap, which takes days.
    func cpu() throws -> CPUTicks { try unwrapped.next() }

    static func pressure(_ level: Int32) throws -> Pressure {
        switch level {
        case 1: .normal
        case 2: .warn
        case 4: .critical
        default: throw Failure(errorDescription: "unknown memory pressure level \(level)")
        }
    }

    static func sysctl<T: BitwiseCopyable>(_ name: String, _ empty: T) throws -> T {
        var value = empty
        var size = MemoryLayout<T>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else {
            throw Failure(errorDescription: "sysctl \(name): \(String(cString: strerror(errno)))")
        }
        guard size == MemoryLayout<T>.size else { throw Failure(errorDescription: "sysctl \(name): a value of another size") }
        return value
    }

    /// One port for the whole run, as every `mach_host_self` adds a reference.
    private static let host = mach_host_self()

    static func kernelTicks() throws -> RawTicks {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard code == KERN_SUCCESS else { throw Failure(errorDescription: "host_statistics: \(String(cString: mach_error_string(code)))") }
        // In the order of CPU_STATE_USER, _SYSTEM, _IDLE and _NICE.
        let (user, system, idle, nice) = info.cpu_ticks
        return RawTicks(user: user, system: system, idle: idle, nice: nice)
    }
}

/// Adds up how far each raw counter went since the reading before.
private final class Unwrapped: Sendable {
    private let read: @Sendable () throws -> KernelCounters.RawTicks
    private let last = Mutex<(raw: KernelCounters.RawTicks, ticks: CPUTicks)?>(nil)

    init(read: @escaping @Sendable () throws -> KernelCounters.RawTicks) { self.read = read }

    func next() throws -> CPUTicks {
        try last.withLock { last in
            let raw = try read()
            let ticks: CPUTicks
            if let (before, sum) = last {
                let busy = [raw.user &- before.user, raw.system &- before.system, raw.nice &- before.nice]
                ticks = CPUTicks(busy: busy.reduce(sum.busy) { $0 + UInt64($1) }, idle: sum.idle + UInt64(raw.idle &- before.idle))
            } else {
                ticks = CPUTicks(busy: UInt64(raw.user) + UInt64(raw.system) + UInt64(raw.nice), idle: UInt64(raw.idle))
            }
            last = (raw, ticks)
            return ticks
        }
    }
}

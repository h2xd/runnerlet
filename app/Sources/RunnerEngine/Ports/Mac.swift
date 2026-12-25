import Foundation
import RunnerWire

/// The counters of macOS.
protocol MacCounters: Sendable {
    func memory() throws -> MacMemory
    func cpu() throws -> CPUTicks
}

struct MacMemory: Sendable, Equatable {
    var pressure: Pressure
    var freePercent: Double
    var swapUsedBytes: Int64
}

/// How long the cores were busy and idle since the Mac started. Only the
/// difference of two readings says something.
struct CPUTicks: Sendable, Equatable {
    var busy: UInt64
    var idle: UInt64

    /// How busy all cores were since `earlier`, from 0 to 100. Nil when no
    /// time went by.
    func busyPercent(since earlier: CPUTicks) -> Double? {
        let (busy, idle) = (Double(busy &- earlier.busy), Double(idle &- earlier.idle))
        return busy + idle > 0 ? busy / (busy + idle) * 100 : nil
    }
}

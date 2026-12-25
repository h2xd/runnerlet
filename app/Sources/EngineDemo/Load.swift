import Foundation
import RunnerWire

@testable import RunnerEngine

/// How a made-up VM uses the Mac: busy in the first minutes, while it installs
/// and builds, and calmer in the tests. The name of the VM decides how much of
/// its limits.
struct Load {
    private static let step = 5.0

    let memLimitBytes: Int64
    private let memory: Double
    private let cpu: Double

    init(of vm: String, _ limits: RunSettings) {
        var dice = Dice(vm)
        memLimitBytes = Int64(limits.memoryMB) << 20
        memory = dice.number(0.2...0.36) * Double(memLimitBytes) * (limits.cpus == 1 ? 2.2 : 1)
        cpu = dice.number(35...72) * Double(limits.cpus)
    }

    func memUsedBytes(age: Double) -> Int64 {
        let share = min(1, 0.2 + age / 300) * (1 + 0.06 * sin(age / 41))
        return Int64(memory * share)
    }

    /// In percent of one core.
    func cpuPercent(age: Double) -> Double {
        cpu * (0.35 + 0.65 * exp(-age / 240)) * (1 + 0.22 * sin(age / 23) + 0.1 * sin(age / 7))
    }

    func cpuTime(age: Double) -> Duration {
        let steps = Int(max(0, age) / Self.step)
        let whole = (0..<steps).reduce(0) { $0 + cpuPercent(age: Double($1) * Self.step) } * Self.step
        let rest = max(0, age) - Double(steps) * Self.step
        return .seconds((whole + rest * cpuPercent(age: Double(steps) * Self.step)) / 100)
    }
}

/// How busy the whole Mac is with VMs that use `jobsCPU` percent of one core.
struct MacLoad {
    static let cores = 10.0

    var jobsCPU: Double
    var vms: Int

    func cpuPercent(at now: Date) -> Double {
        min(100, 5 + 2 * sin(now.timeIntervalSince1970 / 170) + 1.1 * jobsCPU / Self.cores)
    }

    func freePercent(at now: Date) -> Double { 46 - 7 * Double(min(vms, 2)) - 0.9 * Double(max(0, vms - 2)) + 2 * sin(now.timeIntervalSince1970 / 290) }
}

import Foundation
import RunnerWire
import Synchronization

@testable import EngineFakes
@testable import RunnerEngine

/// A Mac that is as busy as its made-up VMs make it.
final class DemoMac: MacCounters {
    private struct Counters {
        var ticks = CPUTicks(busy: 0, idle: 0)
        var readAt = Date.now
    }

    private let containers: DemoContainers
    private let counters = Mutex(Counters())

    init(_ containers: DemoContainers) { self.containers = containers }

    private func load(at now: Date) -> MacLoad {
        let vms = containers.vms.now.vms
        return MacLoad(jobsCPU: vms.reduce(0) { $0 + Load(of: $1.name, containers.scene.limits).cpuPercent(age: now.timeIntervalSince($1.startedAt)) }, vms: vms.count)
    }

    func memory() -> MacMemory { MacMemory(pressure: .normal, freePercent: load(at: .now).freePercent(at: .now), swapUsedBytes: 0) }

    func cpu() -> CPUTicks {
        counters.withLock { counters in
            let now = Date.now
            let ticks = now.timeIntervalSince(counters.readAt) * 100 * MacLoad.cores
            let busy = ticks * load(at: now).cpuPercent(at: now) / 100
            counters.ticks.busy += UInt64(busy)
            counters.ticks.idle += UInt64(ticks - busy)
            counters.readAt = now
            return counters.ticks
        }
    }
}

/// No message leaves the Mac.
struct DemoNotifier: Notifier {
    func send(_ message: PushMessage, to phone: PhonePass) { Log.info("push message: \(message.title): \(message.body)") }
}

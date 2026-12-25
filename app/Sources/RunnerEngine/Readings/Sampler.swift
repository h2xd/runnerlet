import Foundation
import RunnerWire

/// Reads what the VMs and the Mac use. It reads more often while a job VM
/// runs, because a job often lasts only half a minute.
actor Sampler {
    private static let idleInterval: Duration = .seconds(Store.longestSampleGap)
    private static let busyInterval: Duration = .seconds(10)
    /// A CPU percentage needs two readings, so a new job VM gets its second
    /// one soon. Then even a short job has a real value.
    private static let followUp: Duration = .seconds(3)
    /// How long the very first reading of the Mac's CPU looks.
    private static let firstSpan: Duration = .milliseconds(250)

    private let store: Store
    private let containers: any Containers
    private let mac: any MacCounters
    private let clock: any EngineClock

    /// The CPU counter of each VM of the last round, and when it was read.
    private var earlierVMs: [String: (cpuTime: Duration, at: Date)] = [:]
    private var earlierCPU: CPUTicks?

    init(store: Store, containers: any Containers, mac: any MacCounters, clock: any EngineClock) {
        (self.store, self.containers, self.mac, self.clock) = (store, containers, mac, clock)
    }

    func run() async {
        while !Task.isCancelled {
            let wait = await sample()
            try? await clock.sleep(for: wait)
        }
    }

    /// One round of readings. Returns the time to the next one. A source that
    /// fails does not stop the others.
    func sample() async -> Duration {
        let now = clock.now
        var vms: [VMSample] = []
        let wait: Duration
        do {
            let usage = try await containers.usage()
            wait = nextWait(usage.map(\.name))
            vms = samples(of: usage, at: now)
            Log.worked("read the VMs")
        } catch {
            Log.failed("read the VMs", error)
            wait = earlierVMs.keys.contains(where: JobVM.isName) ? Self.busyInterval : Self.idleInterval
        }

        let cpu = await macCPU()
        var host: HostSample?
        do {
            let memory = try mac.memory()
            host = HostSample(
                at: now, pressure: memory.pressure, freePercent: memory.freePercent, swapUsedBytes: memory.swapUsedBytes,
                runningVMs: vms.count, cpuPercent: cpu)
        } catch {
            Log.warning("read the memory of the Mac: \(error.reason)")
        }
        do {
            try store.addSamples(host: host, vms: vms)
        } catch {
            Log.warning("save the readings: \(error.reason)")
        }
        return wait
    }

    /// Call it before `samples`, which replaces the earlier VMs.
    private func nextWait(_ names: [String]) -> Duration {
        let jobs = names.filter(JobVM.isName)
        if jobs.isEmpty { return Self.idleInterval }
        return jobs.allSatisfy { earlierVMs[$0] != nil } ? Self.busyInterval : Self.followUp
    }

    /// The rows get the time of the round. The CPU is worked out with the time
    /// the answer came back, because it takes about 2 seconds. A VM that is
    /// new, or whose counter went back (it started again under its name), has
    /// no CPU value.
    private func samples(of usage: [VMUsage], at now: Date) -> [VMSample] {
        let read = clock.now
        var seen: [String: (cpuTime: Duration, at: Date)] = [:]
        let samples = usage.map { vm in
            var percent: Double?
            if let earlier = earlierVMs[vm.name], read > earlier.at, vm.cpuTime >= earlier.cpuTime {
                percent = (vm.cpuTime - earlier.cpuTime).seconds / read.since(earlier.at).seconds * 100
            }
            seen[vm.name] = (vm.cpuTime, read)
            return VMSample(at: now, vm: vm.name, memUsedBytes: vm.memUsedBytes, memLimitBytes: vm.memLimitBytes, cpuPercent: percent)
        }
        earlierVMs = seen
        return samples
    }

    private func macCPU() async -> Double? {
        do {
            if earlierCPU == nil {
                earlierCPU = try mac.cpu()
                try await clock.sleep(for: Self.firstSpan)
            }
            let ticks = try mac.cpu()
            defer { earlierCPU = ticks }
            return earlierCPU.flatMap(ticks.busyPercent)
        } catch is CancellationError {
            return nil
        } catch {
            Log.warning("read the CPU of the Mac: \(error.reason)")
            return nil
        }
    }
}

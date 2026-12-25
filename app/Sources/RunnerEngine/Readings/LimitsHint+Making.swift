import RunnerWire

extension LimitsHint {
    /// In MB, like the ones below. What macOS keeps for itself.
    private static let memoryOfMac = 4096
    /// Linux and the runner need some on top of what a job uses. A VM with
    /// 1 GB froze with a job that used 800 MB.
    private static let memoryOfLinux = 512
    /// Readings are some seconds apart, so the real peak is higher.
    private static let spare = 1.25
    private static let memoryStep = 512
    private static let leastMemory = 1024
    /// A smaller change is not worth it.
    private static let leastGain = 512

    /// `jobs` are the last ones that passed or failed and have a usage.
    init(after jobs: [JobRow], _ limits: RunSettings, on machine: MachineInfo) {
        let used = jobs.compactMap { job in job.usage.map { (usage: $0, failed: job.result == .failure) } }
        self.init(
            jobs: used.count, memPeakBytes: used.map(\.usage.memPeakBytes).max() ?? 0, cpuPeakPercent: used.compactMap(\.usage.cpuPeakPercent).max())
        guard used.count >= Self.wantedJobs else { return }
        memory = Self.memory(used, limits, room: Int(machine.memoryBytes >> 20) - Self.memoryOfMac)
        cores = Self.cores(used.map(\.usage), limits, ofMac: machine.cores)
    }

    /// Linux fills free RAM with files, so a full VM alone is no sign of too
    /// little. It is one when jobs fail in it.
    private static func memory(_ used: [(usage: JobUsage, failed: Bool)], _ limits: RunSettings, room: Int) -> Change? {
        let now = limits.memoryMB
        let full = used.filter(\.usage.filledMemory)
        guard !full.isEmpty else {
            let peak = used.map { Double($0.usage.memPeakBytes) / 1_048_576 }.max() ?? 0
            let enough = max(leastMemory, (Int(peak * spare) + memoryOfLinux).rounded(upTo: memoryStep))
            return now - enough >= leastGain ? Change(from: now, to: enough) : nil
        }
        // The MB of a limit and those that the VM reports differ a little.
        let failed = full.count { $0.failed && Double($0.usage.memLimitBytes) / 1_048_576 >= Double(now) * 0.95 }
        guard failed >= 2 else { return nil }
        let fits = room / limits.maxVms / memoryStep * memoryStep
        let more = min((now + max(leastGain, now / 2)).rounded(upTo: memoryStep), fits)
        return more - now >= leastGain ? Change(from: now, to: more) : nil
    }

    /// The VMs share the cores of the Mac. So fewer for each one only help
    /// when all of them together may ask for more than there are.
    private static func cores(_ used: [JobUsage], _ limits: RunSettings, ofMac all: Int) -> Change? {
        let now = limits.cpus
        let busy = used.filter { ($0.cpuPeakPercent ?? 0) >= Double($0.cores ?? now) * 90 }
        if busy.count(where: { ($0.cores ?? now) >= now }) * 2 >= used.count {
            let more = min(now + max(1, now / 2), all / limits.maxVms)
            return more > now ? Change(from: now, to: more) : nil
        }
        guard busy.isEmpty, now * limits.maxVms > all, let peak = used.compactMap(\.cpuPeakPercent).max() else { return nil }
        let enough = max(1, Int((peak / 100 * spare).rounded(.up)))
        return enough < now ? Change(from: now, to: enough) : nil
    }
}

extension JobUsage {
    /// At 95 % of its RAM or more.
    var filledMemory: Bool { memLimitBytes > 0 && memPeakBytes * 100 >= memLimitBytes * 95 }
}

extension Int {
    fileprivate func rounded(upTo step: Int) -> Int { (self + step - 1) / step * step }
}

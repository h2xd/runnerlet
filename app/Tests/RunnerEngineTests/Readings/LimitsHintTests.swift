import RunnerWire
import Testing

@testable import RunnerEngine

@Suite struct LimitsHintTests {
    /// Of 16 GB, 12 GB are for jobs.
    private let mac = MachineInfo(name: "Mac", cores: 10, memoryBytes: 16 << 30)

    /// Jobs that used `memory` of `limit` MB and `cpu` of `cores`.
    private func jobs(
        _ count: Int, memory: Int64 = 1000, limit: Int64 = 4096, cpu: Double? = 100, cores: Int? = nil, _ result: JobResult = .success
    ) -> [JobRow] {
        (0..<count).map { _ in
            JobRow(
                id: 1, githubID: 1, repoID: 1, runID: 1, workflow: "CI", name: "", branch: "main", vm: "vm", image: "ubuntu", startedAt: t0,
                finishedAt: t0 + .seconds(60), result: result,
                usage: JobUsage(memPeakBytes: memory << 20, memLimitBytes: limit << 20, cpuPeakPercent: cpu, cores: cores))
        }
    }

    private func hint(_ jobs: [JobRow], at once: Int = 2, memory: String = "4g", cpus: Int = 4) -> LimitsHint {
        LimitsHint(after: jobs, RunSettings(maxVms: once, memory: memory, cpus: cpus), on: mac)
    }

    @Test func beforeFiftyJobsItOnlyCounts() {
        #expect(hint([]) == LimitsHint(jobs: 0, memPeakBytes: 0, cpuPeakPercent: nil))
        #expect(hint(jobs(48) + jobs(1, memory: 1500, cpu: 250)) == LimitsHint(jobs: 49, memPeakBytes: 1500 << 20, cpuPeakPercent: 250))
        #expect(hint(jobs(50)).memory == .init(from: 4096, to: 2048))
    }

    @Test(arguments: [
        // The biggest job counts, with a quarter more and 512 MB for Linux.
        (2048, "4g", 3072), (2000, "4g", 3072), (1100, "4g", 2048),
        // A VM with 1 GB froze with 800 MB in use.
        (800, "4g", 1536), (100, "4g", 1024),
        // Less than half a GB is not worth it, and what fits stays.
        (2400, "4g", 3584), (2500, "4g", nil), (3000, "4g", nil), (1100, "2500m", nil), (800, "2048m", 1536), (100, "1g", nil),
    ] as [(Int64, String, Int?)])
    func lessMemoryIsEnough(peak: Int64, now: String, better: Int?) {
        let limits = RunSettings(memory: now)
        let used = jobs(49, memory: 90, limit: Int64(limits.memoryMB)) + jobs(1, memory: peak, limit: Int64(limits.memoryMB))
        #expect(hint(used, memory: now).memory?.to == better)
    }

    @Test func jobsThatFailWithFullMemoryNeedMore() {
        let full = { (count: Int, result: JobResult) in jobs(count, memory: 1960, limit: 2048, result) }
        let calm = jobs(48, memory: 900, limit: 2048)
        #expect(hint(calm + full(2, .failure), memory: "2g").memory == .init(from: 2048, to: 3072))
        #expect(hint(calm + full(1, .failure) + full(1, .success), memory: "2g").memory == nil, "Linux fills free RAM with files")
        #expect(hint(calm + full(2, .failure), memory: "4g").memory == nil, "they had less than jobs get now")
        #expect(hint(calm + full(2, .failure), at: 4, memory: "2g").memory == .init(from: 2048, to: 3072))
        #expect(hint(calm + full(2, .failure), at: 5, memory: "2g").memory == nil, "more does not fit in this Mac")
    }

    @Test func fewerCoresHelpWhenTheJobsAskForMoreThanThereAre() {
        #expect(hint(jobs(49) + jobs(1, cpu: 202), at: 3).cores == .init(from: 4, to: 3))
        #expect(hint(jobs(50, cpu: 40), at: 3).cores == .init(from: 4, to: 1))
        #expect(hint(jobs(50, cpu: 202), at: 2).cores == nil, "8 of 10 cores")
        #expect(hint(jobs(50, cpu: 300), at: 3).cores == nil)
        #expect(hint(jobs(49) + jobs(1, cpu: 195, cores: 2), at: 3).cores == nil, "one wanted more than it had")
        #expect(hint(jobs(50, cpu: nil), at: 3).cores == nil)
    }

    @Test func moreCoresHelpWhenMostJobsUseAllOfTheirs() {
        let (busy, calm) = (jobs(25, cpu: 185), jobs(25, cpu: 60))
        #expect(hint(busy + calm, cpus: 2).cores == .init(from: 2, to: 3))
        #expect(hint(jobs(24, cpu: 185) + jobs(26, cpu: 60), cpus: 2).cores == nil)
        #expect(hint(busy + calm, at: 5, cpus: 2).cores == nil, "the Mac has no more")
        #expect(hint(jobs(50, cpu: 390), cpus: 4).cores == .init(from: 4, to: 5))
        #expect(hint(jobs(50, cpu: 185, cores: 2), cpus: 3).cores == nil, "jobs get more already")
    }

    @Test func aBetterLimitIsTheLastWord() throws {
        let used = jobs(50, memory: 1500, cpu: 202)
        let first = hint(used, at: 3)
        let (memory, cores) = (try #require(first.memory), try #require(first.cores))
        let next = hint(used, at: 3, memory: "\(memory.to)m", cpus: cores.to)
        #expect(next.memory == nil && next.cores == nil)
    }
}

import Foundation
import RunnerWire
import Testing
@testable import EngineFakes
@testable import RunnerEngine

/// Prints how long the work takes that the engine does again and again while an
/// app is connected: `SPEED=1 scripts/test.sh --filter SpeedTests`
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SPEED"] != nil)) struct SpeedTests {
    /// A year of jobs, and the 30 days of readings that the engine keeps.
    private func rig(jobs: Int) throws -> ServingRig {
        let rig = try ServingRig()
        let token = try rig.token("one")
        for name in 0..<5 { try rig.repo("repo-\(name)", token: token) }
        let now = Int(ServingRig.start.timeIntervalSince1970)
        try rig.store.use { database in
            try database.script("""
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i + 1 < \(jobs))
                INSERT INTO jobs (github_job_id, repo_id, run_id, workflow, branch, runner_name, vm_name, image, started_at, finished_at, result, mem_peak_bytes, mem_limit_bytes, cpu_peak_percent, cpus, name)
                SELECT i, (SELECT min(id) FROM repos) + i % 5, i, 'CI', 'main', 'vm-' || i, 'vm-' || i, 'node', t, t + 90, CASE WHEN i % 9 THEN 'success' ELSE 'failure' END, 900000000, 2147483648, 120, 2, 'test'
                FROM (SELECT i, \(now) - 200 - (31536000 / \(jobs)) * (\(jobs) - 1 - i) AS t FROM n);
                WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i + 1 < 86400)
                INSERT INTO host_samples (ts, pressure, free_percent, swap_used_bytes, running_vms, cpu_percent) SELECT \(now) - 5 - 30 * (86399 - i), 'normal', 60, 0, 0, 5 FROM n;
                """)
        }
        return rig
    }

    private func median(_ times: Int, _ work: () async throws -> Void) async throws -> Double {
        var all: [Double] = []
        for _ in 0..<times {
            let start = ContinuousClock.now
            try await work()
            all.append((ContinuousClock.now - start) / .microseconds(1))
        }
        return all.sorted()[times / 2]
    }

    @Test(arguments: [500, 20_000]) func measures(jobs: Int) async throws {
        let rig = try rig(jobs: jobs)
        _ = try await rig.snapshots.snapshot()
        _ = try rig.store.marks()
        // One alone is shorter than the clock can tell.
        let look = try await median(200) { for _ in 0..<1000 { _ = try rig.store.marks() } } / 1000
        var second = ServingRig.start
        func reading() throws {
            second += 1
            try rig.store.addSamples(host: HostSample(at: second, pressure: .normal, freePercent: 60, swapUsedBytes: 0, runningVMs: 0, cpuPercent: 5), vms: [])
        }
        let write = try await median(300) { try reading() }
        let afterReading = try await median(300) { try reading(); _ = try await rig.snapshots.snapshot() } - write
        let same = try await median(300) { _ = try await rig.snapshots.snapshot() }
        let snapshot = try await rig.snapshots.snapshot()
        let encode = try await median(300) { _ = try JSONEncoder.engine.encode(snapshot) }
        func show(_ value: Double) -> String { String(format: "%.1f", value) }
        print("SPEED \(jobs) jobs, in µs: look \(String(format: "%.3f", look)), snapshot after a reading \(show(afterReading)), snapshot again \(show(same)), encode \(show(encode))")
    }
}

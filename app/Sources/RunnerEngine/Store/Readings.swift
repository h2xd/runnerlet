import Foundation
import RunnerWire

/// What one VM used at one moment.
struct VMSample: Sendable, Equatable {
    var at: Date
    var vm: String
    var memUsedBytes: Int64
    var memLimitBytes: Int64
    /// In percent of one core. Nil in the first reading of a VM, which has no
    /// earlier one to compare with.
    var cpuPercent: Double?

    init(at: Date, vm: String, memUsedBytes: Int64, memLimitBytes: Int64, cpuPercent: Double?) {
        (self.at, self.vm, self.memUsedBytes, self.memLimitBytes, self.cpuPercent) = (at, vm, memUsedBytes, memLimitBytes, cpuPercent)
    }

    /// Very old rows do not say whether their CPU was read. There, 0 means no.
    static let knownCPU = "CASE WHEN coalesce(cpu_known, cpu_percent > 0) THEN cpu_percent END"
    fileprivate static let columns = "ts, vm_name, mem_used_bytes, mem_limit_bytes, \(knownCPU)"

    fileprivate init(_ row: Row) {
        (at, vm, memUsedBytes, memLimitBytes, cpuPercent) = (row[0], row[1], row[2], row[3], row[4])
    }
}

/// How busy the Mac was at one moment.
struct HostSample: Sendable, Equatable {
    var at: Date
    var pressure: Pressure
    var freePercent: Double
    var swapUsedBytes: Int64
    var runningVMs: Int
    /// In percent of all cores.
    var cpuPercent: Double?

    init(at: Date, pressure: Pressure, freePercent: Double, swapUsedBytes: Int64, runningVMs: Int, cpuPercent: Double?) {
        (self.at, self.pressure, self.freePercent) = (at, pressure, freePercent)
        (self.swapUsedBytes, self.runningVMs, self.cpuPercent) = (swapUsedBytes, runningVMs, cpuPercent)
    }

    fileprivate static let columns = "ts, pressure, free_percent, swap_used_bytes, running_vms, cpu_percent"

    fileprivate init(_ row: Row) {
        pressure = Pressure(rawValue: row[1]) ?? .normal
        (at, freePercent, swapUsedBytes, runningVMs, cpuPercent) = (row[0], row[2], row[3], row[4], row[5])
    }
}

/// The readings of the Mac in one stretch of time.
struct HostPoint: Sendable, Equatable {
    var at: Date
    var freePercent: Double
    /// The most at once.
    var runningVMs: Int
    /// The worst one.
    var pressure: Pressure
    var cpuPercent: Double?
    var cpuPeakPercent: Double?
    /// All VMs together, in percent of one core. 0 when none ran.
    var jobsCPUPercent: Double?
}

extension Store {
    /// The longest time between two readings while the engine runs. A mean
    /// counts each reading for the time since the one before, but not for
    /// longer than this: the engine reads more often while jobs run.
    static let longestSampleGap = 30

    func addSamples(host: HostSample?, vms: [VMSample]) throws {
        try use { database in
            try database.transaction {
                if let host {
                    try database.run("""
                        INSERT INTO host_samples (\(HostSample.columns)) VALUES (?, ?, ?, ?, ?, ?)
                        """, host.at, host.pressure.rawValue, host.freePercent, host.swapUsedBytes, host.runningVMs, host.cpuPercent)
                }
                for vm in vms {
                    try database.run("""
                        INSERT INTO vm_samples (ts, vm_name, mem_used_bytes, mem_limit_bytes, cpu_percent, cpu_known) VALUES (?, ?, ?, ?, ?, ?)
                        """, vm.at, vm.vm, vm.memUsedBytes, vm.memLimitBytes, vm.cpuPercent ?? 0, vm.cpuPercent != nil)
                }
            }
        }
    }

    /// The oldest first.
    func vmSamples(since date: Date) throws -> [VMSample] {
        try use { try $0.rows("SELECT \(VMSample.columns) FROM vm_samples WHERE ts >= ? ORDER BY ts, vm_name", date, read: VMSample.init) }
    }

    /// The readings of one VM, the oldest first.
    func vmSamples(of vm: String, from start: Date, through end: Date) throws -> [VMSample] {
        try use {
            try $0.rows(
                "SELECT \(VMSample.columns) FROM vm_samples WHERE vm_name = ? AND ts BETWEEN ? AND ? ORDER BY ts",
                vm, start, end, read: VMSample.init)
        }
    }

    /// The newest reading of each VM, when it is not from before `date`.
    func latestVMSamples(since date: Date) throws -> [VMSample] {
        try use {
            try $0.rows("""
                SELECT \(VMSample.columns) FROM vm_samples WHERE ts = (SELECT max(ts) FROM vm_samples WHERE ts >= ?) ORDER BY vm_name
                """, date, read: VMSample.init)
        }
    }

    /// The oldest first.
    func hostSamples(since date: Date) throws -> [HostSample] {
        try use { try $0.rows("SELECT \(HostSample.columns) FROM host_samples WHERE ts >= ? ORDER BY ts", date, read: HostSample.init) }
    }

    func latestHostSample() throws -> HostSample? {
        try use { try $0.row("SELECT \(HostSample.columns) FROM host_samples ORDER BY ts DESC LIMIT 1", read: HostSample.init) }
    }

    /// Cuts the time from `start` to `end` into `count` stretches and returns
    /// a point for each one that has a reading, the oldest first.
    func hostSeries(from start: Date, to end: Date, points count: Int) throws -> [HostPoint] {
        try use {
            try $0.rows("""
                WITH v AS (
                    SELECT ts, sum(\(VMSample.knownCPU)) AS cpu FROM vm_samples WHERE ts >= ?1 AND ts < ?2 GROUP BY ts
                ), h AS (
                    SELECT h.ts, h.free_percent, h.running_vms, h.pressure, h.cpu_percent,
                        CASE WHEN v.ts IS NOT NULL THEN v.cpu WHEN h.cpu_percent IS NOT NULL THEN 0.0 END AS jobs,
                        max(1, min(?4, h.ts - coalesce(lag(h.ts) OVER (ORDER BY h.ts, h.rowid), h.ts - ?4))) AS seconds
                    FROM host_samples h LEFT JOIN v ON v.ts = h.ts
                    WHERE h.ts >= ?1 AND h.ts < ?2
                )
                SELECT CAST(avg(ts) AS INTEGER), avg(free_percent), max(running_vms),
                    max(CASE pressure WHEN 'critical' THEN 2 WHEN 'warn' THEN 1 ELSE 0 END),
                    sum(cpu_percent * seconds) / sum(CASE WHEN cpu_percent IS NOT NULL THEN seconds END), max(cpu_percent),
                    sum(jobs * seconds) / sum(CASE WHEN jobs IS NOT NULL THEN seconds END)
                FROM h GROUP BY (ts - ?1) * ?3 / (?2 - ?1) ORDER BY 1
                """, start, end, count, Self.longestSampleGap
            ) { row in
                HostPoint(
                    at: row[0], freePercent: row[1], runningVMs: row[2], pressure: [.normal, .warn, .critical][row[3] as Int],
                    cpuPercent: row[4], cpuPeakPercent: row[5], jobsCPUPercent: row[6])
            }
        }
    }

    func forgetSamples(before date: Date) throws {
        try use {
            try $0.run("DELETE FROM vm_samples WHERE ts < ?", date)
            try $0.run("DELETE FROM host_samples WHERE ts < ?", date)
        }
    }
}

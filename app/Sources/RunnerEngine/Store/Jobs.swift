import Foundation
import RunnerWire

/// A job that got a VM.
struct JobRow: Sendable, Equatable, Identifiable {
    var id: Int64
    var githubID: Int64
    var repoID: Int64
    var runID: Int64
    var workflow: String
    /// What the workflow calls it. Empty in old rows.
    var name: String
    var branch: String
    var vm: String
    /// The name of the image it started from. Empty in old rows.
    var image: String
    var startedAt: Date
    var finishedAt: Date?
    var result: JobResult
    /// Nil while it runs, and when it ended before the first reading.
    var usage: JobUsage?
}

extension JobRow {
    fileprivate static let columns = "id, github_job_id, repo_id, run_id, workflow, branch, vm_name, image, started_at, finished_at, result, \(usage), cpus, name"
    private static let usage = "mem_peak_bytes, mem_limit_bytes, cpu_peak_percent"

    /// Notes what a job used at most, with the readings from its start to its
    /// end `?1`. The first one can be a little older than the start.
    fileprivate static let notesUsage = """
        (\(usage)) = (
            SELECT max(mem_used_bytes), max(mem_limit_bytes), max(\(VMSample.knownCPU))
            FROM vm_samples WHERE vm_name = jobs.vm_name AND ts BETWEEN jobs.started_at - \(SnapshotMaker.idleSampling) AND ?1 + 1
        )
        """

    fileprivate init(_ row: Row) {
        (id, githubID, repoID, runID, workflow, branch) = (row[0], row[1], row[2], row[3], row[4], row[5])
        (vm, image, startedAt, finishedAt, name) = (row[6], row[7], row[8], row[9], row[15])
        result = finishedAt == nil ? .running : JobResult(conclusion: row[10])
        if let peak: Int64 = row[11], let limit: Int64 = row[12] {
            usage = JobUsage(memPeakBytes: peak, memLimitBytes: limit, cpuPeakPercent: row[13], cores: row[14])
        }
    }
}

/// The word that says how a job ended, as GitHub writes it. GitHub has more
/// of them, and the engine adds its own.
struct Conclusion: Sendable, Equatable, ExpressibleByStringLiteral {
    var word: String
    init(_ word: String) { self.word = word }
    init(stringLiteral word: String) { self.word = word }

    static let cancelled: Conclusion = "cancelled"
    /// The engine stopped, and the job was not done in time.
    static let drained: Conclusion = "drained"
    /// The VM ended before GitHub gave it the job.
    static let vmExited: Conclusion = "vm_exited"
    /// Nobody could say how the job ended.
    static let unknown: Conclusion = "unknown"
}

extension JobResult {
    /// The words of each result that has more than one. The store counts by
    /// them, too.
    fileprivate static let words: [JobResult: [String]] = [
        .success: ["success"],
        .failure: ["failure", "timed_out", "startup_failure"],
        .stopped: ["cancelled", "drained"],
        .skipped: ["skipped", "neutral"],
    ]

    init(conclusion: String) {
        self = Self.words.first { $0.value.contains(conclusion) }?.key ?? .unknown
    }

    fileprivate var condition: String {
        func list(_ words: [String]) -> String { "(\(words.map { "'\($0)'" }.joined(separator: ", ")))" }
        return switch self {
        case .running: "finished_at IS NULL"
        case .unknown: "finished_at IS NOT NULL AND result NOT IN \(list(Self.words.values.flatMap(\.self)))"
        case .success, .failure, .stopped, .skipped: "result IN \(list(Self.words[self]!))"
        }
    }
}

/// A job that is about to get a VM.
struct NewJob: Sendable {
    var githubID: Int64
    var repoID: Int64
    var runID: Int64
    var workflow: String
    var name = ""
    var branch: String
    var vm: String
    var image: String
    /// The cores that the VM gets.
    var cores: Int?
}

/// Jobs added up. `seconds` is the time of the finished ones together.
struct JobTally: Sendable, Equatable {
    var total = 0
    var success = 0
    var failure = 0
    var stopped = 0
    var running = 0
    var seconds = 0

    static func += (sum: inout JobTally, more: JobTally) {
        sum.total += more.total
        sum.success += more.success
        sum.failure += more.failure
        sum.stopped += more.stopped
        sum.running += more.running
        sum.seconds += more.seconds
    }

    func stats(days: Int) -> JobStats {
        let finished = total - running
        return JobStats(
            days: days, total: total, success: success, failure: failure, stopped: stopped, other: finished - success - failure - stopped,
            running: running, avgSeconds: Int((Double(seconds) / Double(max(finished, 1))).rounded()))
    }
}

/// The jobs of one repository that started on one day.
struct RepoDay: Sendable, Equatable {
    var repoID: Int64
    var day: Day
}

extension Store {
    /// Adds a job that starts now. GitHub can queue the same job again; then
    /// its old row starts over.
    func startJob(_ job: NewJob, at now: Date) throws -> Int64 {
        try use {
            try $0.row("""
                INSERT INTO jobs (github_job_id, repo_id, run_id, workflow, branch, runner_name, vm_name, image, started_at, cpus, name)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6, ?7, ?8, ?9, ?10)
                ON CONFLICT (repo_id, github_job_id) DO UPDATE SET
                    runner_name = ?6, vm_name = ?6, image = ?7, started_at = ?8, cpus = ?9, finished_at = NULL, result = '',
                    mem_peak_bytes = NULL, mem_limit_bytes = NULL, cpu_peak_percent = NULL
                RETURNING id
                """, job.githubID, job.repoID, job.runID, job.workflow, job.branch, job.vm, job.image, now, job.cores, job.name) { $0[0] }
        }.found()
    }

    /// Ends a job. When it is over already, its first result stays and this
    /// returns false.
    @discardableResult
    func finishJob(_ id: Int64, at end: Date, _ conclusion: Conclusion) throws -> Bool {
        try use {
            try $0.run(
                "UPDATE jobs SET finished_at = ?1, result = ?2, \(JobRow.notesUsage) WHERE id = ?3 AND finished_at IS NULL",
                end, conclusion.word, id)
        } > 0
    }

    /// Replaces the result of a job that is over, when a better one is known.
    func correctJob(_ id: Int64, endedAt end: Date, _ conclusion: Conclusion) throws {
        try change("UPDATE jobs SET finished_at = ?1, result = ?2, \(JobRow.notesUsage) WHERE id = ?3", end, conclusion.word, id)
    }

    /// Gives a job the VM of another one, which gets its VM. Returns false when
    /// no job has this VM.
    func exchangeVMs(of job: JobRow, with vm: String) throws -> Bool {
        try use { database in
            try database.transaction {
                let moved = try database.run("UPDATE jobs SET vm_name = ?1, runner_name = ?1 WHERE vm_name = ?2", job.vm, vm)
                guard moved > 0 else { return false }
                try database.run("UPDATE jobs SET vm_name = ?1, runner_name = ?1 WHERE id = ?2", vm, job.id)
                return true
            }
        }
    }

    func job(_ id: Int64) throws -> JobRow {
        try jobs("WHERE id = ?", [id]).first.found()
    }

    func job(repoID: Int64, githubID: Int64) throws -> JobRow? {
        try jobs("WHERE repo_id = ? AND github_job_id = ?", [repoID, githubID]).first
    }

    /// The job that a VM runs, which is mostly the one that it was made for.
    func job(in vm: JobVM) throws -> JobRow? {
        guard let key = vm.job else { return nil }
        if let own = try job(repoID: key.repoID, githubID: key.githubID), own.vm == vm.name { return own }
        return try jobs("WHERE repo_id = ? AND vm_name = ?", [key.repoID, vm.name]).first
    }

    /// The jobs that run, the oldest first.
    func openJobs() throws -> [JobRow] { try jobs("WHERE finished_at IS NULL ORDER BY started_at", []) }

    /// The jobs that are over, the last finish first. Without a repository,
    /// of all of them.
    func finishedJobs(ofRepo repoID: Int64? = nil, limit: Int) throws -> [JobRow] {
        let order = "finished_at IS NOT NULL ORDER BY finished_at DESC, id DESC LIMIT ?"
        guard let repoID else { return try jobs("WHERE \(order)", [limit]) }
        return try jobs("WHERE repo_id = ? AND \(order)", [repoID, limit])
    }

    /// The jobs that run, then the others with the last finish first.
    func jobs(_ query: JobQuery, limit: Int) throws -> [JobRow] {
        // Only the first way can use the index.
        let end = query.measured == true ? "finished_at" : "coalesce(finished_at, 9223372036854775807)"
        var conditions = ["(?1 IS NULL OR repo_id = ?1)", "(?3 IS NULL OR (\(end), id) < (SELECT \(end), id FROM jobs WHERE id = ?3))"]
        if let result = query.result { conditions.append(result.condition) }
        if query.measured == true {
            conditions.append("finished_at IS NOT NULL AND mem_limit_bytes > 0 AND (\(JobResult.success.condition) OR \(JobResult.failure.condition))")
        }
        if let after = query.after { _ = try job(after) }
        return try jobs(
            "WHERE \(conditions.joined(separator: " AND ")) ORDER BY \(end) DESC, id DESC LIMIT ?2", [query.repoId, limit, query.after])
    }

    private func jobs(_ rest: String, _ values: [(any SQLValue & Sendable)?]) throws -> [JobRow] {
        try use { try $0.rows("SELECT \(JobRow.columns) FROM jobs \(rest)", values: values, read: JobRow.init) }
    }

    /// Deletes the jobs that are over and started before `date`.
    func forgetJobs(before date: Date) throws {
        _ = try use { try $0.run("DELETE FROM jobs WHERE started_at < ? AND finished_at IS NOT NULL", date) }
    }

    /// A number that grows whenever a job starts, changes, ends or is deleted.
    func jobChanges() throws -> Int { try use { $0.jobChanges } }

    /// When the oldest of the jobs that started since `date` did.
    func firstStart(since date: Date) throws -> Date? {
        try use { try $0.row("SELECT started_at FROM jobs WHERE started_at >= ? ORDER BY started_at LIMIT 1", date) { $0[0] } }
    }

    /// The jobs that started since `date`, added up by repository.
    func tallies(since date: Date) throws -> [Int64: JobTally] {
        let rows = try use {
            try $0.rows("""
                SELECT repo_id, count(*), sum(\(JobResult.success.condition)), sum(\(JobResult.failure.condition)),
                    sum(\(JobResult.stopped.condition)), sum(\(JobResult.running.condition)), coalesce(sum(finished_at - started_at), 0)
                FROM jobs WHERE started_at >= ? GROUP BY repo_id
                """, date
            ) { row -> (Int64, JobTally) in
                (row[0], JobTally(total: row[1], success: row[2], failure: row[3], stopped: row[4], running: row[5], seconds: row[6]))
            }
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    /// The jobs by day and repository. Each day goes from its start to that of
    /// the next one, and the last has no end. A day with no job is not there.
    func jobsPerDay(_ days: [(date: String, start: Date)]) throws -> [RepoDay] {
        guard !days.isEmpty else { return [] }
        let ends = days.dropFirst().map(\.start) + [.distantFuture]
        let table = days.map { _ in "(?, ?, ?)" }.joined(separator: ", ")
        let values: [(any SQLValue & Sendable)?] = zip(days, ends).flatMap { [$0.date, $0.start, $1] as [(any SQLValue & Sendable)?] }
        return try use {
            try $0.rows("""
                WITH days(day, start, stop) AS (VALUES \(table))
                SELECT repo_id, day, count(*), sum(\(JobResult.success.condition)), sum(\(JobResult.failure.condition))
                FROM days JOIN jobs ON started_at >= start AND started_at < stop GROUP BY day, repo_id ORDER BY day, repo_id
                """, values: values
            ) { row in
                let (total, success, failure): (Int, Int, Int) = (row[2], row[3], row[4])
                return RepoDay(repoID: row[0], day: Day(date: row[1], success: success, failure: failure, other: total - success - failure))
            }
        }
    }
}

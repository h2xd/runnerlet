import Foundation

/// What a runner looks like right now. The engine sends one after every change.
public struct Snapshot: Codable, Sendable, Equatable {
    public var now: Date
    public var version: String
    public var machine: MachineInfo
    public var startedAt: Date?
    public var slots: Int
    /// Nil while new jobs start.
    public var pause: Pause?
    /// The pattern of the jobs that a pause is about, also while there is
    /// none. Nil when it is about all jobs.
    public var pausePattern: String?
    public var draining: Bool
    public var drainEndsAt: Date?
    public var running: [RunningJob]
    public var mac: MacReading?
    public var history: [HistoryPoint]
    /// The jobs that are over, the last finish first.
    public var recent: [Job]
    public var stats: JobStats
    public var days: [Day]
    public var repos: [RepoStatus]
    public var building: Bool
    public var problems: [Problem]
    public var needs: Need?
    /// What a workflow writes behind `runs-on` to run here.
    public var label: String?
    /// Nil from an older engine.
    public var limitsHint: LimitsHint?

    /// What a runner needs before it can take a job.
    public enum Need: String, Codable, Sendable {
        case repo
        /// Every repository is off.
        case `switch`
        /// Every repository that is on lacks one.
        case token
        /// No repository that takes jobs has one that is built.
        case image
    }

    public init(
        now: Date, version: String, machine: MachineInfo, startedAt: Date?, slots: Int, pause: Pause?, pausePattern: String?, draining: Bool,
        drainEndsAt: Date?, running: [RunningJob], mac: MacReading?, history: [HistoryPoint], recent: [Job], stats: JobStats, days: [Day], repos: [RepoStatus],
        building: Bool, problems: [Problem], needs: Need?, label: String?, limitsHint: LimitsHint? = nil
    ) {
        (self.now, self.version, self.machine, self.startedAt, self.slots) = (now, version, machine, startedAt, slots)
        (self.pause, self.pausePattern, self.draining, self.drainEndsAt) = (pause, pausePattern, draining, drainEndsAt)
        (self.running, self.mac, self.history, self.recent) = (running, mac, history, recent)
        (self.stats, self.days, self.repos) = (stats, days, repos)
        (self.building, self.problems, self.needs, self.label, self.limitsHint) = (building, problems, needs, label, limitsHint)
    }
}

/// What does not change while the engine runs.
public struct MachineInfo: Codable, Sendable, Equatable {
    public var name: String
    public var cores: Int
    public var memoryBytes: Int64

    public init(name: String, cores: Int, memoryBytes: Int64) {
        (self.name, self.cores, self.memoryBytes) = (name, cores, memoryBytes)
    }
}

/// A job at work in its VM. `cpuPercent` is in percent of one core.
public struct RunningJob: Codable, Sendable, Equatable, Identifiable {
    public var vm: String
    /// Nil when the engine does not know the job of the VM.
    public var jobId: Int64?
    public var repoId: RepoStatus.ID
    public var repo: String
    public var workflow: String
    public var branch: String
    public var startedAt: Date
    public var memUsedBytes: Int64
    public var memLimitBytes: Int64
    public var cpuPercent: Double?
    public var memWarning: Bool

    public var id: String { vm }

    public init(
        vm: String, jobId: Int64?, repoId: RepoStatus.ID, repo: String, workflow: String, branch: String, startedAt: Date,
        memUsedBytes: Int64, memLimitBytes: Int64, cpuPercent: Double?, memWarning: Bool
    ) {
        (self.vm, self.jobId, self.repoId, self.repo) = (vm, jobId, repoId, repo)
        (self.workflow, self.branch, self.startedAt) = (workflow, branch, startedAt)
        (self.memUsedBytes, self.memLimitBytes, self.cpuPercent, self.memWarning) = (memUsedBytes, memLimitBytes, cpuPercent, memWarning)
    }
}

/// How busy the whole Mac is, in percent of all its cores and all its RAM.
public struct MacReading: Codable, Sendable, Equatable {
    public var at: Date
    public var cpuPercent: Double?
    public var memUsedPercent: Double
    public var pressure: Pressure
    public var swapUsedBytes: Int64
    public var stale: Bool

    public init(at: Date, cpuPercent: Double?, memUsedPercent: Double, pressure: Pressure, swapUsedBytes: Int64, stale: Bool) {
        (self.at, self.cpuPercent, self.memUsedPercent) = (at, cpuPercent, memUsedPercent)
        (self.pressure, self.swapUsedBytes, self.stale) = (pressure, swapUsedBytes, stale)
    }
}

/// How short of memory macOS is.
public enum Pressure: String, Codable, Sendable {
    case normal, warn, critical
}

/// One step of the small charts. Both CPU numbers are in percent of the
/// whole Mac.
public struct HistoryPoint: Codable, Sendable, Equatable {
    public var at: Date
    public var cpuPercent: Double?
    public var jobsCpuPercent: Double?
    public var memUsedPercent: Double

    public init(at: Date, cpuPercent: Double?, jobsCpuPercent: Double?, memUsedPercent: Double) {
        (self.at, self.cpuPercent, self.jobsCpuPercent, self.memUsedPercent) = (at, cpuPercent, jobsCpuPercent, memUsedPercent)
    }
}

public struct Job: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: Int64
    public var repoId: Int64
    public var repo: String
    public var workflow: String
    /// What the workflow calls it. Nil for an old job.
    public var name: String?
    public var branch: String
    /// The name of the image it started from. Empty for an old job.
    public var image: String
    public var result: JobResult
    public var startedAt: Date
    public var finishedAt: Date?
    /// Nil while it runs, and when nothing read what it used.
    public var usage: JobUsage?

    public var duration: TimeInterval? { finishedAt.map { max(0, $0.timeIntervalSince(startedAt)) } }

    public init(
        id: Int64, repoId: Int64, repo: String, workflow: String, name: String? = nil, branch: String, image: String, result: JobResult,
        startedAt: Date, finishedAt: Date?, usage: JobUsage? = nil
    ) {
        (self.id, self.repoId, self.repo, self.workflow, self.name, self.branch) = (id, repoId, repo, workflow, name, branch)
        (self.image, self.result, self.startedAt, self.finishedAt, self.usage) = (image, result, startedAt, finishedAt, usage)
    }
}

/// What a job used at most, and what it was given.
public struct JobUsage: Codable, Sendable, Equatable, Hashable {
    public var memPeakBytes: Int64
    public var memLimitBytes: Int64
    /// In percent of one core. Nil when nothing read it.
    public var cpuPeakPercent: Double?
    /// Nil for an old job.
    public var cores: Int?

    public init(memPeakBytes: Int64, memLimitBytes: Int64, cpuPeakPercent: Double?, cores: Int?) {
        (self.memPeakBytes, self.memLimitBytes, self.cpuPeakPercent, self.cores) = (memPeakBytes, memLimitBytes, cpuPeakPercent, cores)
    }
}

/// What the last jobs used, and the limits that fit them better.
public struct LimitsHint: Codable, Sendable, Equatable {
    /// It takes so many jobs before there is a better limit, and it looks at
    /// no more than these.
    public static let wantedJobs = 50

    public struct Change: Codable, Sendable, Equatable {
        public var from: Int
        public var to: Int
        public var isMore: Bool { to > from }

        public init(from: Int, to: Int) { (self.from, self.to) = (from, to) }
    }

    /// The jobs it looked at.
    public var jobs: Int
    /// The most that one of them used.
    public var memPeakBytes: Int64
    /// In percent of one core.
    public var cpuPeakPercent: Double?
    /// In MB for each job. Nil when the limit fits.
    public var memory: Change?
    /// Cores for each job. Nil when the limit fits.
    public var cores: Change?

    public init(jobs: Int, memPeakBytes: Int64, cpuPeakPercent: Double?, memory: Change? = nil, cores: Change? = nil) {
        (self.jobs, self.memPeakBytes, self.cpuPeakPercent, self.memory, self.cores) = (jobs, memPeakBytes, cpuPeakPercent, memory, cores)
    }
}

/// How a job or one of its steps ended.
public enum JobResult: String, Codable, Sendable {
    case running, success, failure, stopped, skipped, unknown
}

/// How the jobs of one repository run.
public struct RepoStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    /// "owner/name"
    public var name: String
    /// Whether it is on and has a token.
    public var takesJobs: Bool
    public var stats: JobStats
    public var days: [Day]
    /// Its last jobs that are over, the last finish first.
    public var recent: [Job]

    public init(id: Int64, name: String, takesJobs: Bool, stats: JobStats, days: [Day], recent: [Job]) {
        (self.id, self.name, self.takesJobs, self.stats, self.days, self.recent) = (id, name, takesJobs, stats, days, recent)
    }
}

/// The jobs of the last `days` days.
public struct JobStats: Codable, Sendable, Equatable {
    public var days: Int
    public var total: Int
    public var success: Int
    public var failure: Int
    public var stopped: Int
    public var other: Int
    public var running: Int
    public var avgSeconds: Int

    public init(days: Int, total: Int, success: Int, failure: Int, stopped: Int, other: Int, running: Int, avgSeconds: Int) {
        (self.days, self.total, self.success, self.failure) = (days, total, success, failure)
        (self.stopped, self.other, self.running, self.avgSeconds) = (stopped, other, running, avgSeconds)
    }
}

/// The jobs of one day. `date` is YYYY-MM-DD on the runner Mac.
public struct Day: Codable, Sendable, Equatable, Identifiable {
    public var date: String
    public var success: Int
    public var failure: Int
    public var other: Int

    public var id: String { date }
    public var total: Int { success + failure + other }

    public init(date: String, success: Int = 0, failure: Int = 0, other: Int = 0) {
        (self.date, self.success, self.failure, self.other) = (date, success, failure, other)
    }
}

/// Something the user should know about.
public struct Problem: Codable, Sendable, Equatable, Identifiable {
    public enum Level: String, Codable, Sendable { case warning = "warn", error }
    public enum Kind: String, Codable, Sendable {
        case tokenRejected = "token-rejected", tokenExpiring = "token-expiring"
        /// It never expires, and nobody replaced it for a long time.
        case tokenOld = "token-old"
        /// The keychain has it, but does not give it to this version of the engine.
        case tokenLocked = "token-locked"
        case tokenMissing = "token-missing"
        case buildFailed = "build-failed", imageOld = "image-old", imageMissing = "image-missing", imageUnknown = "image-unknown"
        case workerStuck = "worker-stuck", checkFailed = "check-failed"
        case containerDown = "container-down", containerMissing = "container-missing"
        /// Another version of the container tool answers in another way.
        case containerUnknown = "container-unknown"
        /// This Mac has no internet.
        case offline
        case githubDown = "github-down"
        /// GitHub takes no more questions for a while.
        case githubWait = "github-wait"
        case repoRefused = "repo-refused", repoPublic = "repo-public", startFailed = "start-failed"
        /// The VMs of a job stop right after their start.
        case vmStops = "vm-stops"
        /// Jobs wait behind one that this Mac does not take.
        case jobsBehind = "jobs-behind"
        /// Jobs wait behind one from a fork, which this Mac does not run.
        case forkInLine = "fork-in-line"
        /// The pattern for the jobs of this Mac gave no answer in time.
        case patternSlow = "pattern-slow"
        /// One that this version of the app does not know.
        case other

        public init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    public var kind: Kind
    public var level: Level
    public var text: String
    /// The id of the token, the repository, the image or the job that it is
    /// about, as its kind says.
    public var about: Int64?

    public var id: String { kind.rawValue + text }

    public init(_ kind: Kind, _ level: Level, _ text: String, about: Int64? = nil) {
        (self.kind, self.level, self.text, self.about) = (kind, level, text, about)
    }
}

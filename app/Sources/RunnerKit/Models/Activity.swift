import RunnerWire

/// What a runner is doing, as one thing. The menu bar, the panel and the
/// window all go by it.
public enum Activity: Equatable, Sendable {
    case working(jobs: Int)
    case stopping(jobs: Int)
    case building
    case paused
    case needs(Snapshot.Need)
    /// A problem keeps every job from starting.
    case blocked
    /// All is well, there is just nothing to do.
    case resting
}

extension Snapshot {
    public var activity: Activity {
        if draining { return .stopping(jobs: running.count) }
        if !running.isEmpty { return .working(jobs: running.count) }
        if building { return .building }
        if let pause, pause.only == nil { return .paused }
        if let needs { return .needs(needs) }
        if problems.contains(where: \.kind.stopsJobs) { return .blocked }
        return .resting
    }

    /// Whether no job ever ran here.
    public var isNew: Bool { recent.isEmpty && stats.total == 0 }

    public func running(of repo: RepoStatus) -> [RunningJob] { running.filter { $0.repoId == repo.id } }

    /// `running` while a job is at work, else how the last one ended. Nil
    /// means that none ever ran.
    public func result(of repo: RepoStatus) -> JobResult? {
        running(of: repo).isEmpty ? repo.recent.first?.result : .running
    }
}

extension Problem.Kind {
    var stopsJobs: Bool { [.containerDown, .containerMissing, .containerUnknown, .githubDown, .startFailed].contains(self) }
}

extension JobResult {
    public var word: String {
        switch self {
        case .running: "Running"
        case .success: "Passed"
        case .failure: "Failed"
        case .stopped: "Stopped"
        case .skipped: "Skipped"
        case .unknown: "Unknown"
        }
    }
}

extension JobStats {
    /// The share of the jobs that passed, of those that passed or failed.
    public var successRate: Double? {
        let judged = success + failure
        return judged == 0 ? nil : Double(success) / Double(judged)
    }
}

/// How much is in use, from 0 to 1. `mac` counts everything, `jobs` only the
/// job VMs. Nil means that no reading is there yet.
public struct Usage: Sendable, Equatable {
    public var mac: Double?
    public var jobs: Double?

    public init(mac: Double?, jobs: Double?) {
        self.mac = mac.map { min(max($0, 0), 1) }
        self.jobs = jobs.map { min(max($0, 0), 1) }
    }
}

extension Snapshot {
    public var cpu: Usage {
        // The CPU of a VM is known from its second reading on.
        let known = running.compactMap(\.cpuPercent)
        let ofOneCore = known.isEmpty && !running.isEmpty ? nil : known.reduce(0, +)
        return Usage(mac: mac?.cpuPercent.map { $0 / 100 }, jobs: ofOneCore.map { $0 / 100 / Double(max(machine.cores, 1)) })
    }

    public var memory: Usage {
        let used = running.map(\.memUsedBytes).reduce(0, +)
        return Usage(mac: mac.map { $0.memUsedPercent / 100 }, jobs: Double(used) / Double(max(machine.memoryBytes, 1)))
    }
}

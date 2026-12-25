import RunnerWire

/// A job that waits on GitHub and has no VM here.
struct Asked: Sendable {
    var job: QueuedJob
    var request: ImageRequest
    /// The labels of the runner that is made for it.
    let runnerLabels: [String]
    /// In small letters, because GitHub does not tell them apart.
    fileprivate let wants: Set<String>
    private let offers: Set<String>

    init(_ job: QueuedJob, _ request: ImageRequest) {
        (self.job, self.request) = (job, request)
        runnerLabels = ["self-hosted", "linux", "arm64"] + request.labels
        wants = Self.wants(job)
        offers = Set(runnerLabels.map { $0.lowercased() })
    }

    fileprivate static func wants(_ job: QueuedJob) -> Set<String> { Set(job.labels.map { $0.lowercased() }) }

    /// Whether its runner could end up with a job of these labels. GitHub
    /// gives a job to any runner that has them all.
    fileprivate func couldGet(aJobWith labels: Set<String>) -> Bool { labels.isSubset(of: offers) }
}

/// What this Mac does with the jobs of one repository that wait on GitHub.
///
/// A pattern that gives no answer never lets a job start: this Mac does not
/// take the job, or the pause holds it.
struct JobSorting: Sendable {
    /// Jobs that do not start.
    struct Kept: Sendable, Equatable {
        /// Those that the pattern is about.
        var matching = 0
        /// Those that wait because GitHub could give their VM to one of the
        /// others.
        var behind = 0
    }

    /// How many wait because GitHub could give their VM to a job from outside.
    private(set) var behindOutside = 0
    /// They start as soon as there is a place.
    private(set) var open: [Asked] = []
    /// This Mac does not take them.
    private(set) var declined = Kept()
    /// How many of `declined` had no answer in time.
    private(set) var undecided = 0
    /// A pause holds them.
    private(set) var held = Kept()

    /// `outside` are the jobs that this Mac never runs, whatever they ask for.
    init(_ asked: [Asked], outside: [QueuedJob] = [], of repo: String, _ settings: RunSettings, hold: Hold?) async {
        let foreign = Set(outside.map(Asked.wants))
        let names = asked.map { JobNames(repo: repo, workflow: $0.job.workflow, job: $0.job.name, branch: $0.job.branch) }
        let found = await Self.answers(of: settings.jobPattern, for: names)
        let isTaken: JobPattern.Answer = settings.leavesMatches ? .noMatch : .match
        let paused = if let hold { await Self.answers(of: hold.pattern, for: names) } else { names.map { _ in JobPattern.Answer.noMatch } }

        var (left, late, rest): (Set<Set<String>>, Set<Set<String>>, [Asked]) = ([], [], [])
        for (place, one) in asked.enumerated() {
            if found[place] != isTaken {
                declined.matching += 1
                if found[place] == .undecided { undecided += 1 }
                left.insert(one.wants)
            } else if paused[place] != .noMatch {
                held.matching += 1
                late.insert(one.wants)
            } else {
                rest.append(one)
            }
        }
        for one in rest {
            if foreign.contains(where: one.couldGet(aJobWith:)) {
                behindOutside += 1
            } else if left.contains(where: one.couldGet(aJobWith:)) {
                declined.behind += 1
            } else if late.contains(where: one.couldGet(aJobWith:)) {
                held.behind += 1
            } else {
                open.append(one)
            }
        }
    }

    /// Without a pattern, every job matches.
    private static func answers(of pattern: String, for names: [JobNames]) async -> [JobPattern.Answer] {
        if pattern.isEmpty { return names.map { _ in .match } }
        guard let pattern = try? JobPattern(pattern) else { return names.map { _ in .undecided } }
        return await pattern.answers(for: names)
    }
}

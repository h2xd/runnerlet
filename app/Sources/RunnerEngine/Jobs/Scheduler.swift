import Foundation
import RunnerWire

struct SchedulerState: Sendable, Equatable {
    var running: [JobVM]
    /// Nil while new jobs start.
    var pause: Pause?
    /// The jobs that a pause is about. Nil for all of them.
    var pausePattern: String?
    var draining: Bool
    /// When the last VM has to be done. Only known while draining.
    var drainEndsAt: Date?
    /// What keeps jobs from starting.
    var problems: [Problem]
}

enum SchedulerError: Error {
    /// The repository has no token, so GitHub cannot be asked.
    case noToken
    /// The job is over, or somebody else is ending it right now.
    case notRunning
}

/// Whether GitHub took the cancel of a run.
enum CancelAnswer: Sendable {
    case told
    /// The token may not cancel runs.
    case refused
    /// GitHub was not asked, or gave no answer.
    case silent
}

/// Asks GitHub for jobs, and starts a VM for each one.
///
/// A VM takes one job and is gone after it. The places are one pool: when
/// jobs of several repositories wait, the repositories take turns.
actor Scheduler {
    /// A job whose VM ends this soon, this many times, rests for a while.
    private static let crashLifetime: Duration = .seconds(20)
    private static let crashLimit = 3
    private static let crashRest: Duration = .minutes(10)
    /// How long a repository is left alone after GitHub refused its token.
    private static let refusedRest: Duration = .minutes(15)
    /// How often GitHub is asked for the result of a job before it counts as
    /// unknown.
    private static let resultAttempts = 5
    /// The most minutes between two tries to start a VM.
    private static let longestStartRest = 5
    private static let drainPoll: Duration = .seconds(5)
    private static let killLimit: Duration = .seconds(20)
    private static let answerLimit: Duration = .seconds(10)
    /// How long a drain waits for a container tool that does not answer.
    private static let silenceLimit: Duration = .minutes(1)
    /// A cancelled job gets no new VM for this long, because GitHub shows it
    /// as queued for a while, or for good when the token may not cancel.
    private static let cancelRest: Duration = .hours(1)

    private struct Access: Hashable {
        var repoID: Int64
        var tokenID: Int64?
        init(_ repo: RepoRow) { (repoID, tokenID) = (repo.id, repo.tokenID) }
    }

    private struct Rest {
        var until: Date
        /// Whether it ends early, as soon as the token is good again.
        var isForToken: Bool
    }

    private struct JobRest {
        var until: Date
        /// Whether its VMs stop right after their start.
        var isForCrashes = false
    }

    /// Jobs that start or fail together, because they ask for the same.
    private struct StartKey: Hashable {
        var repoID: Int64
        var labels: Set<String>
        init(_ next: Waiting, of repo: RepoRow) { (repoID, labels) = (repo.id, Set(next.labels)) }
    }

    /// What a VM is started with. A new try makes sense when any of it changed.
    private struct Attempt: Equatable {
        var repo: RepoRow
        var image: BuiltImage
        var settings: RunSettings
    }

    /// How often in a row no VM started, and until when none is tried.
    private struct StartRest {
        var attempt: Attempt
        var failures = 0
        var until = Date.distantPast
    }

    private let store: Store
    private let secrets: Secrets
    private let checks: TokenChecks
    private let github: any GitHub
    private let containers: any Containers
    private let clock: any EngineClock
    private let timeZone: TimeZone

    private var running: [JobVM] = []
    private var starting = false
    private var worksWithoutStarts = 0
    private var plan = PausePlan()
    private var lastHold: Hold?
    private var held: [RepoRow.ID: JobSorting.Kept] = [:]
    private var nap: Task<Void, Never>?
    private var looksAgain = false
    private var drainStart: Date?
    private var drainEndsAt: Date?
    private var troubles = Troubles()
    private var wakesContainers = false
    /// Since when the container tool does not answer.
    private var silentSince: Date?

    private var rounds = 0
    private var restingRepos: [Access: Rest] = [:]
    private var restingJobs: [JobKey: JobRest] = [:]
    private var restingStarts: [StartKey: StartRest] = [:]
    private var crashes: [JobKey: Int] = [:]
    private var lastSeen: [String: Date] = [:]
    private var resultReads: [JobRow.ID: Int] = [:]
    private var cancelling: Set<JobRow.ID> = []

    private var turnTaken = false
    private var inLine: [CheckedContinuation<Void, Never>] = []

    init(
        store: Store, secrets: Secrets, checks: TokenChecks, github: any GitHub, containers: any Containers, clock: any EngineClock,
        timeZone: TimeZone = .autoupdatingCurrent
    ) {
        (self.store, self.secrets, self.checks) = (store, secrets, checks)
        (self.github, self.containers, self.clock, self.timeZone) = (github, containers, clock, timeZone)
    }

    var state: SchedulerState {
        SchedulerState(
            running: running, pause: pause, pausePattern: plan.rule.pattern.isEmpty ? nil : plan.rule.pattern,
            draining: drainStart != nil, drainEndsAt: drainEndsAt, problems: troubles.problems)
    }

    /// Whether no VM runs. When the container tool does not answer, this goes
    /// by the last poll.
    func isIdle() async -> Bool {
        guard !starting else { return false }
        let vms = try? await withTimeout(Self.answerLimit) { [containers] in try await containers.list() }
        return vms.map { $0.allSatisfy { !JobVM.isName($0.name) } } ?? running.isEmpty
    }

    /// Starts no job until `work` is done. Jobs that run go on.
    func withoutStarts<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        worksWithoutStarts += 1
        defer { worksWithoutStarts -= 1 }
        return try await work()
    }

    var takesNoJobs: Bool { drainStart != nil || worksWithoutStarts > 0 }

    /// Starts Apple's service when it is off, as it is after a restart of the Mac.
    /// Only once: a user who turns it off later has a reason.
    func wakeContainers() async {
        do {
            _ = try await containers.list()
        } catch ContainerError.failed {
            wakesContainers = true
            defer { wakesContainers = false }
            Log.info("starting Apple’s container service")
            do {
                try await containers.startService()
                looksAgain = true
                nap?.cancel()
            } catch {
                Log.error("start Apple’s container service: \(error.reason)")
            }
        } catch {}
    }

    // MARK: Polling

    /// Polls until the task is cancelled.
    func run() async {
        while !Task.isCancelled {
            let wait = await poll()
            guard !looksAgain else { continue }
            let nap = Task { [clock] in _ = try? await clock.sleep(for: wait) }
            self.nap = nap
            await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
        }
    }

    /// Looks once at the VMs and at GitHub, and returns the time to the next
    /// look.
    func poll() async -> Duration {
        await takeTurn()
        defer { endTurn() }
        looksAgain = false
        var wait: Duration = .seconds(RunSettings().pollSeconds)
        do {
            let settings = try store.runSettings()
            wait = .seconds(settings.pollSeconds)
            if drainStart == nil { try await look(settings) }
        } catch {
            Log.error("poll: \(error.reason)")
        }
        // A second later, so that the pause is over for sure.
        return hold?.until.map { min(wait, $0.since(clock.now) + .seconds(1)) } ?? wait
    }

    private func look(_ settings: RunSettings) async throws {
        plan = try store.pausePlan()
        noteHold()
        let repos = try store.repos()
        troubles.beginPoll(of: repos)
        restingJobs = restingJobs.filter { $0.value.until > clock.now }
        restingStarts = restingStarts.filter { start, _ in repos.contains { $0.id == start.repoID && $0.takesJobs } }
        guard try await lookAtVMs(repos) else { return }
        if takesNoJobs {
            // The image that a job waits for is probably being built.
            troubles.forget { if case .image = $0 { true } else { false } }
        } else {
            guard try await startJobs(of: repos, settings) else { return }
        }
        containersWork()
    }

    /// Lets one poll or one look of the drain run at a time. All other calls
    /// go through in between, so a job can be cancelled while the container
    /// tool hangs.
    private func takeTurn() async {
        if turnTaken {
            await withCheckedContinuation { inLine.append($0) }
        } else {
            turnTaken = true
        }
    }

    private func endTurn() {
        if inLine.isEmpty { turnTaken = false } else { inLine.removeFirst().resume() }
    }

    /// Learns which VMs run, and closes the jobs whose VM is gone. Returns
    /// false when the container tool does not answer.
    private func lookAtVMs(_ repos: [RepoRow]) async throws -> Bool {
        do {
            running = try await containers.list().compactMap(JobVM.init).sorted { ($0.startedAt, $0.name) < ($1.startedAt, $1.name) }
        } catch {
            containersFailed(error)
            return false
        }
        silentSince = nil
        let names = Set(running.map(\.name))
        for job in try store.openJobs() {
            if names.contains(job.vm) {
                lastSeen[job.vm] = clock.now
            } else if let repo = repos.first(where: { $0.id == job.repoID }) {
                // The one before it may have changed places with it.
                try await close(store.job(job.id), of: repo)
            }
        }
        return true
    }

    // MARK: Pausing

    private var hold: Hold? { plan.hold(at: clock.now, timeZone) }

    private var pause: Pause? {
        hold.map { hold in
            let behind = held.values.reduce(0) { $0 + $1.behind }
            return Pause(
                cause: hold.cause, until: hold.until, only: hold.pattern.isEmpty ? nil : hold.pattern,
                waiting: held.values.reduce(behind) { $0 + $1.matching }, behind: behind)
        }
    }

    /// Without an end, new jobs wait until `resume`.
    func pause(until end: Date?, everything: Bool) throws {
        if let end, end <= clock.now { throw Invalid("This time is over. Choose a later one.") }
        try changePlan { $0.choice = .paused(until: end, everything: everything) }
    }

    func resume() throws {
        try changePlan { $0 = $0.resumed(at: clock.now, timeZone) }
    }

    func save(_ rule: PauseRule) throws {
        let rule = try rule.checked()
        try changePlan { plan in
            // Whoever changes the hours wants them to hold, also when they
            // resumed early today.
            let hasNewHours = (rule.usesHours, rule.hours) != (plan.rule.usesHours, plan.rule.hours)
            if hasNewHours, case .running = plan.choice { plan.choice = nil }
            plan.rule = rule
        }
    }

    private func changePlan(_ change: (inout PausePlan) -> Void) throws {
        var plan = try store.pausePlan()
        change(&plan)
        try store.save(plan)
        self.plan = plan
        noteHold()
        looksAgain = true
        nap?.cancel()
    }

    private func noteHold() {
        let hold = hold
        guard hold != lastHold else { return }
        lastHold = hold
        guard let hold else { return note(.setup, "new jobs start again") }
        let who = hold.pattern.isEmpty ? "new jobs wait" : "new jobs that match “\(hold.pattern)” wait"
        note(.setup, "\(who) until \(hold.until.map { $0.time(seenFrom: clock.now, in: timeZone) } ?? "someone resumes")")
    }

    // MARK: The end of a job

    private func close(_ job: JobRow, of repo: RepoRow) async throws {
        let isFirstRead = resultReads[job.id] == nil
        resultReads[job.id, default: 0] += 1
        var (end, runner) = await end(of: job, repo)
        let job = try move(job, to: runner)
        if end == nil, isRunning(job.vm) { return resultReads[job.id] = nil }
        if isFirstRead { try noteCrash(of: job, repo) }
        if end == nil, resultReads[job.id, default: 0] >= Self.resultAttempts { end = (.unknown, clock.now) }
        if let end { try finish(job, of: repo, at: end.at, end.conclusion) }
    }

    /// GitHub gives a job to any runner with its labels, so it may run in the VM
    /// that was made for another one. Then the two jobs change places here, and
    /// each one ends with the VM that it ran in.
    private func move(_ job: JobRow, to runner: String?) throws -> JobRow {
        guard let runner, runner != job.vm, try store.exchangeVMs(of: job, with: runner) else { return job }
        Log.info("job \(job.githubID) runs in \(runner), not in \(job.vm)")
        return try store.job(job.id)
    }

    private func isRunning(_ vm: String) -> Bool { running.contains { $0.name == vm } }

    private func finish(_ job: JobRow, of repo: RepoRow, at end: Date, _ conclusion: Conclusion) throws {
        let closed = try store.finishJob(job.id, at: end, conclusion)
        forget(job)
        guard closed else { return }
        Log.info("job \(job.githubID) of \(repo.fullName) ended: \(conclusion.word), VM \(job.vm)")
        let how = switch JobResult(conclusion: conclusion.word) {
        case .success: "passed"
        case .failure: "failed"
        case .stopped: "was stopped"
        case .skipped: "was skipped"
        case .unknown, .running: "ended without a result"
        }
        try store.addEvent(.vm, "\(title(job.workflow, of: repo)) \(how)", at: clock.now)
    }

    private func title(_ workflow: String, of repo: RepoRow) -> String {
        "\(workflow.isEmpty ? "A job" : workflow) of \(repo.fullName)"
    }

    private func forget(_ job: JobRow) {
        resultReads[job.id] = nil
        lastSeen[job.vm] = nil
    }

    /// How GitHub says that a job ended, and which runner had it. The end is nil
    /// when GitHub does not say it yet.
    private func end(of job: JobRow, _ repo: RepoRow) async -> (end: (conclusion: Conclusion, at: Date)?, runner: String?) {
        guard let tokenID = repo.tokenID else { return ((.unknown, clock.now), nil) }
        do {
            let token = try await secrets.secret(of: tokenID)
            let report = try await github.job(job.githubID, of: repo.fullName, token: token)
            return switch report.state {
            case .over(let conclusion, let at): ((conclusion, at ?? clock.now), report.runner)
            case .queued: ((.vmExited, clock.now), nil)
            case .running: (nil, report.runner)
            }
        } catch VaultError.missing {
            return ((.unknown, clock.now), nil)
        } catch {
            Log.warning("read the result of job \(job.githubID) of \(repo.fullName): \(error.reason)")
            return (nil, nil)
        }
    }

    private func noteCrash(of job: JobRow, _ repo: RepoRow) throws {
        guard let seen = lastSeen[job.vm] else { return }
        guard seen.since(job.startedAt) < Self.crashLifetime else {
            crashes[job.key] = nil
            return
        }
        crashes[job.key, default: 0] += 1
        guard crashes[job.key, default: 0] >= Self.crashLimit else { return }
        crashes[job.key] = nil
        restingJobs[job.key] = JobRest(until: clock.now + Self.crashRest, isForCrashes: true)
        let text = "the VM of job \(job.githubID) of \(repo.fullName) ended within \(Int(Self.crashLifetime.seconds)) seconds, "
            + "\(Self.crashLimit) times in a row, so the job waits for \(Int(Self.crashRest.seconds / 60)) minutes"
        Log.warning(text)
        try store.addEvent(.vmFailed, text, at: clock.now)
    }

    // MARK: The start of a job

    /// A job that waits, with all that its VM needs.
    private struct Waiting {
        var job: QueuedJob
        var labels: [String]
        var image: ImageRow
        var built: BuiltImage
    }

    private struct Line {
        var repo: RepoRow
        var token: String
        var waiting: [Waiting]
    }

    /// Fills the free places, one job of each repository per round. Another
    /// repository goes first in every poll. Returns false when the container
    /// tool does not answer.
    private func startJobs(of repos: [RepoRow], _ settings: RunSettings) async throws -> Bool {
        var free = settings.maxVms - running.count
        let tokens = try store.tokens()
        noteWaits(for: repos)
        let taking = repos.filter { repo in repo.takesJobs && !rests(repo, tokens.first { $0.id == repo.tokenID }) }
        // Without a free place, this still counts the jobs that a pause holds.
        let hold = hold
        held = hold == nil ? [:] : held.filter { id, _ in taking.contains { $0.id == id } }
        guard free > 0 || hold != nil, !taking.isEmpty else {
            troubles.forget { if case .rule = $0 { true } else { false } }
            return true
        }
        let first = rounds % taking.count
        rounds += 1

        let images = try store.images()
        var built: [BuiltImage]?
        var lines: [Line] = []
        for repo in taking[first...] + taking[..<first] {
            guard let token = await secret(of: repo) else { continue }
            let (queued, isAsked): ([QueuedJob], Bool?)
            do {
                queued = try await github.queuedJobs(of: repo.fullName, token: token)
                isAsked = queued.contains { $0.origin.isFork } ? try await github.requiresApproval(in: repo.fullName, token: token) : nil
            } catch {
                try await githubFailed(for: repo, error)
                continue
            }
            troubles.worked(.github)
            troubles.worked(.repo(repo.id))
            noteCrashes(among: queued, of: repo)
            let approvalSince = try isAsked.flatMap { try store.noteApproval(in: repo.id, isAsked: $0, at: clock.now) }
            let outside = queued.filter { !$0.isAllowed(approvalSince: approvalSince) }
            let asked: [Asked] = try queued.filter { !outside.contains($0) }.compactMap { job in
                try ImageRequest(job.labels, repoLabel: repo.label).flatMap { try needsVM(job, of: repo) ? Asked(job, $0) : nil }
            }
            let sorting = await JobSorting(asked, outside: outside, of: repo.fullName, settings, hold: hold)
            if hold != nil { held[repo.id] = sorting.held }
            let early = approvalSince == nil ? 0 : outside.count { $0.origin.isFork && ImageRequest($0.labels, repoLabel: repo.label) != nil }
            noteRule(sorting, early: early, of: repo)
            let wanted = sorting.open
            if !wanted.isEmpty, built == nil {
                do {
                    built = try await containers.images()
                } catch {
                    containersFailed(error)
                    return false
                }
            }
            let waiting = findImages(for: wanted, of: repo, images, built: built ?? [])
            endStartRests(of: repo) { start in !waiting.contains { StartKey($0, of: repo) == start } }
            lines.append(Line(repo: repo, token: token, waiting: waiting.filter { !rests($0, of: repo, settings) }))
        }

        while free > 0, lines.contains(where: { !$0.waiting.isEmpty }) {
            for at in lines.indices where free > 0 && !lines[at].waiting.isEmpty {
                // Someone may have changed them while GitHub was asked.
                guard !takesNoJobs, hold == self.hold, try store.runSettings() == settings else { return true }
                let next = lines[at].waiting.removeFirst()
                let repo = lines[at].repo
                guard try store.repos().contains(repo) else {
                    lines[at].waiting = []
                    continue
                }
                do {
                    try await start(next, of: repo, token: lines[at].token, settings)
                    endStartRests(of: repo) { $0 == StartKey(next, of: repo) }
                    free -= 1
                } catch let error as GitHubError where error.holdsRepoBack || error.isSilence {
                    try await githubFailed(for: repo, error)
                    lines[at].waiting = []
                } catch let error as SQLiteError {
                    throw error
                } catch {
                    Log.warning("start job \(next.job.id) of \(repo.fullName): \(error.reason)")
                    let text = "A job of \(repo.fullName) does not start: \(error.plainReason)."
                    troubles.failed(.start(repo.id), Problem(.startFailed, .error, text, about: repo.id))
                    startFailed(next, of: repo, settings)
                    lines[at].waiting.removeAll { StartKey($0, of: repo) == StartKey(next, of: repo) }
                }
            }
        }
        return true
    }

    private func rests(_ next: Waiting, of repo: RepoRow, _ settings: RunSettings) -> Bool {
        guard let rest = restingStarts[StartKey(next, of: repo)] else { return false }
        return rest.until > clock.now && rest.attempt == Attempt(repo: repo, image: next.built, settings: settings)
    }

    private func endStartRests(of repo: RepoRow, _ isOver: (StartKey) -> Bool) {
        restingStarts = restingStarts.filter { start, _ in start.repoID != repo.id || !isOver(start) }
        if !restingStarts.keys.contains(where: { $0.repoID == repo.id }) { troubles.worked(.start(repo.id)) }
    }

    /// Each try registers a runner on GitHub that nobody uses. So the first one
    /// is repeated soon, and the next ones come after 1, 2, 4 and 5 minutes.
    private func startFailed(_ next: Waiting, of repo: RepoRow, _ settings: RunSettings) {
        let attempt = Attempt(repo: repo, image: next.built, settings: settings)
        let last = restingStarts[StartKey(next, of: repo)].flatMap { $0.attempt == attempt ? $0 : nil }
        let failures = (last?.failures ?? 0) + 1
        let minutes = failures < 2 ? 0 : min(1 << min(failures - 2, 8), Self.longestStartRest)
        restingStarts[StartKey(next, of: repo)] = StartRest(attempt: attempt, failures: failures, until: clock.now + .minutes(minutes))
    }

    /// Tells the user until when GitHub is not asked for jobs, because it said
    /// that this Mac asks too often.
    private func noteWaits(for repos: [RepoRow]) {
        for repo in repos where repo.takesJobs {
            guard let rest = restingRepos[Access(repo)], !rest.isForToken, rest.until > clock.now else { continue }
            let text = "GitHub asks this Mac to wait until \(rest.until.time(in: timeZone)). New jobs of \(repo.fullName) start after that."
            troubles.failed(.repo(repo.id), Problem(.githubWait, .warning, text, about: repo.id))
        }
    }

    /// Tells the user about a job in line whose VMs keep stopping.
    private func noteCrashes(among jobs: [QueuedJob], of repo: RepoRow) {
        let rests = jobs.compactMap { restingJobs[JobKey(repoID: repo.id, githubID: $0.id)] }.filter(\.isForCrashes)
        guard let last = rests.map(\.until).min() else { return troubles.worked(.crash(repo.id)) }
        let text = "The VM for a job of \(repo.fullName) stopped right after its start, \(Self.crashLimit) times. The runner tries again at "
            + "\(last.time(in: timeZone)). Too little RAM or an old image can be the reason."
        troubles.failed(.crash(repo.id), Problem(.vmStops, .error, text, about: repo.imageID))
    }

    /// Tells the user about jobs that do not start because of another one that
    /// this Mac does not take. `early` counts those from forks that are in line
    /// since before GitHub asked.
    private func noteRule(_ sorting: JobSorting, early: Int, of repo: RepoRow) {
        let behind = sorting.declined.behind
        if sorting.undecided > 0 {
            let text = "The pattern takes too long to search \(sorting.undecided) \(sorting.undecided == 1 ? "job" : "jobs") of \(repo.fullName). "
                + "This Mac leaves such a job on GitHub."
            troubles.failed(.rule(repo.id), Problem(.patternSlow, .warning, text, about: repo.id))
        } else if sorting.behindOutside > 0 {
            let count = sorting.behindOutside
            let text = "\(count == 1 ? "1 job" : "\(count) jobs") of \(repo.fullName) could start here, but a job from a fork with the same label is "
                + "in line. GitHub could mix them up. Cancel the one from the fork."
            troubles.failed(.rule(repo.id), Problem(.forkInLine, .warning, text, about: repo.id))
        } else if early > 0 {
            let text = "\(early == 1 ? "1 job from a fork is" : "\(early) jobs from forks are") in line for \(repo.fullName) since before GitHub asked "
                + "you first. This Mac leaves \(early == 1 ? "it" : "them") there. Cancel the run. If you trust its code, run it again."
            troubles.failed(.rule(repo.id), Problem(.forkInLine, .warning, text, about: repo.id))
        } else if behind > 0 {
            let text = "\(behind == 1 ? "1 job" : "\(behind) jobs") of \(repo.fullName) could start here, but a job with the same label is in line "
                + "that this Mac does not take. GitHub could mix them up."
            troubles.failed(.rule(repo.id), Problem(.jobsBehind, .warning, text, about: repo.id))
        } else {
            troubles.worked(.rule(repo.id))
        }
    }

    /// Whether a job of this repository has no VM and may get one.
    private func needsVM(_ job: QueuedJob, of repo: RepoRow) throws -> Bool {
        let key = JobKey(repoID: repo.id, githubID: job.id)
        guard restingJobs[key] == nil, !running.contains(where: { $0.job == key }) else { return false }
        guard let known = try store.job(repoID: repo.id, githubID: job.id) else { return true }
        return known.finishedAt != nil
    }

    /// Finds the image of each job. A job whose image is not there stays in
    /// line, and the user is told.
    private func findImages(
        for jobs: [Asked], of repo: RepoRow, _ images: [ImageRow], built: [BuiltImage]
    ) -> [Waiting] {
        var ready: [Waiting] = []
        var lacking: Problem?
        for one in jobs {
            guard let image = one.request.image(from: images, of: repo) else {
                let name = (one.request.imageName ?? "").line(upTo: 40)
                lacking = Problem(.imageUnknown, .error, "A job of \(repo.fullName) asks for the image “\(name)”, which does not exist.")
                continue
            }
            guard let made = built.first(where: { $0.tag == image.tag }) else {
                let text = "A job of \(repo.fullName) waits for the image “\(image.name)”, which is not built yet."
                lacking = Problem(.imageMissing, .error, text, about: image.id)
                continue
            }
            ready.append(Waiting(job: one.job, labels: one.runnerLabels, image: image, built: made))
        }
        if let lacking {
            troubles.failed(.image(repo.id), lacking)
        } else {
            troubles.worked(.image(repo.id))
        }
        return ready
    }

    private func start(_ next: Waiting, of repo: RepoRow, token: String, _ settings: RunSettings) async throws {
        starting = true
        defer { starting = false }
        let job = next.job
        var vm = JobVM(for: JobKey(repoID: repo.id, githubID: job.id), startedAt: clock.now)
        let config = try await github.jitConfig(
            for: repo.fullName, token: token, runner: vm.name, labels: next.labels)
        try await containers.run(
            VMSpec(name: vm.name, image: next.image.tag, memory: settings.memory, cpus: settings.cpus, jitConfig: config))
        vm.startedAt = clock.now
        running.append(vm)
        lastSeen[vm.name] = vm.startedAt
        Log.info("job \(job.id) of \(repo.fullName) started in \(vm.name), image \(next.image.name)")
        _ = try store.startJob(
            NewJob(
                githubID: job.id, repoID: repo.id, runID: job.runID, workflow: job.workflow, name: job.name, branch: job.branch, vm: vm.name,
                image: next.image.name, cores: settings.cpus),
            at: vm.startedAt)
        try store.addEvent(.vm, "\(title(job.workflow, of: repo)) started", at: vm.startedAt)
    }

    // MARK: Failures

    private func containersWork() {
        troubles.worked(.containers)
        Log.worked("container tool")
    }

    private func containersFailed(_ error: any Error) {
        Log.failed("container tool", error)
        silentSince = silentSince ?? clock.now
        restingStarts = [:]
        let problem = switch error as? ContainerError {
        case .notInstalled: Problem(.containerMissing, .error, "Apple’s container tool is not installed. No job can start.")
        case .unreadable:
            Problem(.containerUnknown, .error, "Apple’s container tool has a version that this Runnerlet does not know. No job can start.")
        case _ where wakesContainers:
            Problem(.other, .warning, "Apple’s container service is starting. The first time, this takes a few minutes.")
        default: Problem(.containerDown, .error, "Apple’s container service does not answer. No job can start.")
        }
        troubles.failed(.containers, problem)
    }

    private func githubFailed(for repo: RepoRow, _ error: any Error) async throws {
        switch error {
        case let refusal as GitHubError where refusal == .tokenRefused || refusal.lack != nil:
            restingRepos[Access(repo)] = Rest(until: clock.now + Self.refusedRest, isForToken: true)
            let text = "GitHub rejected the token for \(repo.fullName)"
            Log.warning(text)
            if let id = repo.tokenID { try await checks.noteRefusal(ofToken: id, refusal) }
            try store.addEvent(.token, text, at: clock.now)
        case GitHubError.rateLimited(let wait):
            restingRepos[Access(repo)] = Rest(until: clock.now + wait, isForToken: false)
            Log.warning("GitHub asks to wait \(Int(wait.seconds)) seconds with \(repo.fullName)")
        case GitHubError.refused(404, _):
            Log.warning("GitHub does not find \(repo.fullName)")
            troubles.failed(.repo(repo.id), Problem(.repoRefused, .error, repo.notFound, about: repo.id))
        case GitHubError.offline:
            troubles.failed(.github, Problem(.offline, .warning, "This Mac has no connection to the internet. New jobs start when it is back."))
        case GitHubError.refused(let status, _) where status < 500:
            Log.warning("the jobs of \(repo.fullName): \(error.reason)")
            let text = "GitHub does not list the jobs of \(repo.fullName): \(error.plainReason)."
            troubles.failed(.repo(repo.id), Problem(.repoRefused, .error, text, about: repo.id))
        default:
            Log.warning("the jobs of \(repo.fullName): \(error.reason)")
            troubles.failed(.github, Problem(.githubDown, .warning, "GitHub does not answer. The runner tries again on its own."))
        }
    }

    /// Whether GitHub is not asked about a repository now.
    private func rests(_ repo: RepoRow, _ token: TokenRow?) -> Bool {
        guard let rest = restingRepos[Access(repo)], rest.until > clock.now else { return false }
        return !rest.isForToken || token?.status == .rejected
    }

    private func secret(of repo: RepoRow) async -> String? {
        guard let id = repo.tokenID else { return nil }
        return try? await secrets.secret(of: id)
    }

    // MARK: One job

    /// Throws a `VaultError` when the token of the repository cannot be read.
    func steps(ofJob id: JobRow.ID) async throws -> [JobSteps.Step] {
        let job = try store.job(id)
        let repo = try store.repo(job.repoID)
        guard let tokenID = repo.tokenID else { throw SchedulerError.noToken }
        let token = try await secrets.secret(of: tokenID)
        return try await withTimeout(Self.answerLimit) { [github] in
            try await github.job(job.githubID, of: repo.fullName, token: token).steps
        }
    }

    /// Ends the VM of a job, also a frozen one, and asks GitHub to cancel its
    /// run. When GitHub does not take that, the job is cancelled here all the
    /// same.
    func cancel(job id: JobRow.ID) async throws -> CancelAnswer {
        let job = try store.job(id)
        guard job.finishedAt == nil, cancelling.insert(id).inserted else { throw SchedulerError.notRunning }
        defer { cancelling.remove(id) }
        let repo = try store.repo(job.repoID)
        restingJobs[job.key] = JobRest(until: clock.now + Self.cancelRest)
        async let answer = report(on: job, repo)
        let told = await cancelRun(of: job, repo)
        let report = await answer
        let moved = try move(job, to: report?.runner), vm = moved.vm
        do {
            try await withTimeout(Self.killLimit) { [containers] in try await containers.kill(vm) }
        } catch ContainerError.notFound {
        } catch {
            let text = "could not end the VM \(vm) of job \(job.githubID) of \(repo.fullName)"
            Log.error("\(text): \(error.reason)")
            try store.addEvent(.vmFailed, text, at: clock.now)
            throw error
        }
        running.removeAll { $0.name == vm }
        if case .over(let conclusion, let at) = report?.state, JobResult(conclusion: conclusion.word) != .stopped {
            try finish(moved, of: repo, at: at ?? clock.now, conclusion)
            return told
        }
        try store.correctJob(id, endedAt: clock.now, .cancelled)
        forget(moved)
        Log.info("job \(job.githubID) of \(repo.fullName) cancelled by hand, VM \(vm)")
        try store.addEvent(.vm, "\(title(job.workflow, of: repo)) was stopped by hand", at: clock.now)
        return told
    }

    /// What GitHub knows about a job. Nobody has to ask when no other VM runs
    /// that could have it.
    private func report(on job: JobRow, _ repo: RepoRow) async -> JobReport? {
        guard running.contains(where: { $0.name != job.vm }), job.githubID != 0, let token = await secret(of: repo) else { return nil }
        return try? await withTimeout(Self.answerLimit) { [github] in try await github.job(job.githubID, of: repo.fullName, token: token) }
    }

    private func cancelRun(of job: JobRow, _ repo: RepoRow) async -> CancelAnswer {
        guard job.runID != 0, let token = await secret(of: repo) else { return .silent }
        do {
            try await withTimeout(Self.answerLimit) { [github] in try await github.cancelRun(job.runID, of: repo.fullName, token: token) }
            return .told
        } catch GitHubError.runIsOver {
            return .told
        } catch {
            Log.warning("cancel run \(job.runID) of \(repo.fullName): \(error.reason)")
            return error as? GitHubError == .tokenRefused ? .refused : .silent
        }
    }

    // MARK: Stopping

    /// Takes no more jobs and returns when no job runs. A VM may go on for as
    /// long as its repository allows, and is stopped then. When the task is
    /// cancelled, this returns and leaves the VMs alone.
    func drain() async {
        let start = clock.now
        drainStart = start
        note(.lifecycle, "drain started")
        while !Task.isCancelled {
            await takeTurn()
            let wait = await drainStep(since: start)
            endTurn()
            guard let wait else {
                drainEndsAt = nil
                note(.lifecycle, "drain finished")
                return
            }
            try? await clock.sleep(for: wait)
        }
    }

    /// Stops the VMs whose time is up. Returns when to look again, or nil
    /// when there is nothing left to wait for.
    private func drainStep(since start: Date) async -> Duration? {
        do {
            let repos = try store.repos()
            let standard: Duration = .minutes(RepoSettings().drainMinutes)
            func end(ofRepo id: RepoRow.ID?) -> Date { start + (repos.first { $0.id == id }?.drainWait ?? standard) }

            let answers = try await lookAtVMs(repos)
            let jobs = try store.openJobs()
            guard answers else {
                // Without the tool nobody can say which VMs run, or stop them.
                // When the user logs out, it is gone for good, and macOS waits
                // for this program. VMs that are still there go on, and the
                // next start finds them, or asks GitHub how their jobs ended.
                let last = min(jobs.map { end(ofRepo: $0.repoID) }.max() ?? start, (silentSince ?? clock.now) + Self.silenceLimit)
                drainEndsAt = last
                return last <= clock.now ? nil : min(Self.drainPoll, last.since(clock.now))
            }
            containersWork()
            var next = Self.drainPoll
            var last = start
            for vm in running {
                let end = end(ofRepo: vm.job?.repoID)
                last = max(last, end)
                guard end <= clock.now else {
                    next = min(next, end.since(clock.now))
                    continue
                }
                do {
                    try await stop(vm)
                } catch {
                    Log.error("end \(vm.name): \(error.reason)")
                    continue
                }
                Log.info("stopped \(vm.name), its time was up")
                running.removeAll { $0.name == vm.name }
                if let job = jobs.first(where: { $0.vm == vm.name }), let repo = repos.first(where: { $0.id == job.repoID }) {
                    try finish(job, of: repo, at: clock.now, .drained)
                }
            }
            drainEndsAt = last
            return running.isEmpty ? nil : next
        } catch {
            Log.error("drain: \(error.reason)")
            return Self.drainPoll
        }
    }

    /// A frozen VM does not stop when it is asked to, so its process is ended.
    private func stop(_ vm: JobVM) async throws {
        do {
            try await containers.stop(vm.name)
        } catch ContainerError.notFound {
        } catch {
            try Task.checkCancellation()
            Log.warning("stop \(vm.name): \(error.reason)")
            do {
                try await withTimeout(Self.killLimit) { [containers] in try await containers.kill(vm.name) }
            } catch ContainerError.notFound {}
        }
    }

    private func note(_ kind: EventKind, _ text: String) {
        do {
            try store.addEvent(kind, text, at: clock.now)
        } catch {
            Log.error("save an event: \(error.reason)")
        }
    }
}

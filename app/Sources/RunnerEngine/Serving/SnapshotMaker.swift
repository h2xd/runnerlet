import Foundation
import RunnerWire

/// Puts together everything that the menu bar and the overview show.
struct SnapshotMaker: Sendable {
    /// The seconds between two readings while no job runs.
    static let idleSampling = 30
    /// An older reading says nothing about now.
    static let freshReading: Duration = .seconds(3 * idleSampling)
    private static let statsDays = 14
    private static let recentJobs = 12
    private static let jobsPerRepo = 10
    private static let historySpan: Duration = .minutes(30)
    private static let historyPoints = 60

    private let store: Store
    private let scheduler: Scheduler
    private let images: ImageBuilder
    private let alerts: AlertCenter
    private let clock: any EngineClock
    private let timeZone: TimeZone
    private let version: String
    private let machine: MachineInfo

    init(
        store: Store, scheduler: Scheduler, images: ImageBuilder, alerts: AlertCenter, clock: any EngineClock, version: String,
        machine: MachineInfo, timeZone: TimeZone = .autoupdatingCurrent
    ) {
        (self.store, self.scheduler, self.images, self.alerts) = (store, scheduler, images, alerts)
        (self.clock, self.version, self.machine, self.timeZone) = (clock, version, machine, timeZone)
    }

    func snapshot() async throws -> Snapshot {
        let state = await scheduler.state
        let imageStates: [ImageState]
        do {
            imageStates = try await images.states()
            Log.worked("image states")
        } catch {
            Log.failed("image states", error)
            imageStates = []
        }
        var problems = state.problems
        do {
            problems += try await alerts.problems()
        } catch {
            Log.warning("problem check: \(error.reason)")
            problems.append(Problem(.checkFailed, .warning, "The problem check failed. See the runner log."))
        }

        let now = clock.now
        let repos = try store.repos()
        let names = repos.names
        let building = await images.isBuilding
        var needs: Snapshot.Need?
        let ready = repos.first(where: \.takesJobs)
        if ready == nil {
            needs = repos.isEmpty ? .repo : repos.contains(where: \.enabled) ? .token : .switch
        } else if !imageStates.isEmpty, !building {
            let canStart = repos.contains { repo in repo.takesJobs && imageStates.contains { $0.id == repo.imageID && $0.built } }
            if !canStart { needs = .image }
        }

        let tallies = try store.tallies(since: now - .days(Self.statsDays))
        let (dates, counted) = try jobsPerDay(until: now)
        let repoStatuses = try repos.map { repo in
            RepoStatus(
                id: repo.id, name: repo.fullName, takesJobs: repo.takesJobs,
                stats: tallies[repo.id, default: JobTally()].stats(days: Self.statsDays),
                days: days(dates, counted.filter { $0.repoID == repo.id }),
                recent: try store.finishedJobs(ofRepo: repo.id, limit: Self.jobsPerRepo).map { $0.job(named: names) })
        }
        let all = tallies.values.reduce(into: JobTally()) { $0 += $1 }
        let settings = try store.runSettings()

        return Snapshot(
            now: now, version: version, machine: machine, startedAt: try store.lastStart(), slots: settings.maxVms,
            pause: state.pause, pausePattern: state.pausePattern, draining: state.draining, drainEndsAt: state.drainEndsAt,
            running: try running(state.running, names, now), mac: try macReading(now), history: try history(now),
            recent: try store.finishedJobs(limit: Self.recentJobs).map { $0.job(named: names) },
            stats: all.stats(days: Self.statsDays), days: days(dates, counted), repos: repoStatuses, building: building,
            problems: problems, needs: needs, label: ready?.label, limitsHint: try limitsHint(settings))
    }

    private func limitsHint(_ settings: RunSettings) throws -> LimitsHint {
        LimitsHint(after: try store.jobs(JobQuery(measured: true), limit: LimitsHint.wantedJobs), settings, on: machine)
    }

    private func running(_ vms: [JobVM], _ names: [Int64: String], _ now: Date) throws -> [RunningJob] {
        let readings = try store.latestVMSamples(since: now - Self.freshReading)
        return try vms.map { vm in
            let job = try store.job(in: vm)
            let reading = readings.first { $0.vm == vm.name }
            let repoID = vm.job?.repoID ?? 0
            return RunningJob(
                vm: vm.name, jobId: job?.id, repoId: repoID, repo: names.name(ofRepo: repoID), workflow: job?.workflow ?? "",
                branch: job?.branch ?? "", startedAt: vm.startedAt, memUsedBytes: reading?.memUsedBytes ?? 0,
                memLimitBytes: reading?.memLimitBytes ?? 0, cpuPercent: reading?.cpuPercent, memWarning: reading?.nearLimit ?? false)
        }
    }

    private func macReading(_ now: Date) throws -> MacReading? {
        try store.latestHostSample().map {
            MacReading(
                at: $0.at, cpuPercent: $0.cpuPercent, memUsedPercent: 100 - $0.freePercent, pressure: $0.pressure,
                swapUsedBytes: $0.swapUsedBytes, stale: now.since($0.at) > Self.freshReading)
        }
    }

    private func history(_ now: Date) throws -> [HistoryPoint] {
        try store.hostSeries(from: now - Self.historySpan, to: now + .seconds(1), points: Self.historyPoints).map { point in
            HistoryPoint(
                at: point.at, cpuPercent: point.cpuPercent, jobsCpuPercent: point.jobsCPUPercent.map { $0 / Double(machine.cores) },
                memUsedPercent: 100 - point.freePercent)
        }
    }

    /// The dates of the last days, the oldest first, and the jobs of those
    /// that have any.
    private func jobsPerDay(until now: Date) throws -> (dates: [String], counted: [RepoDay]) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        let days = (1 - Self.statsDays...0).map { number in
            let start = calendar.date(byAdding: .day, value: number, to: today)!
            return (date: start.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()), start: start)
        }
        return (days.map(\.date), try store.jobsPerDay(days))
    }

    /// A day with no job is there too.
    private func days(_ dates: [String], _ counted: [RepoDay]) -> [Day] {
        dates.map { date in
            counted.lazy.map(\.day).filter { $0.date == date }.reduce(into: Day(date: date)) { sum, day in
                sum.success += day.success
                sum.failure += day.failure
                sum.other += day.other
            }
        }
    }
}

extension [RepoRow] {
    /// "owner/name" of each repository by its id.
    var names: [Int64: String] { Dictionary(uniqueKeysWithValues: map { ($0.id, $0.fullName) }) }
}

extension [Int64: String] {
    func name(ofRepo id: Int64) -> String { self[id] ?? "repo \(id)" }
}

extension JobRow {
    func job(named names: [Int64: String]) -> Job {
        Job(
            id: id, repoId: repoID, repo: names.name(ofRepo: repoID), workflow: workflow,
            name: name.isEmpty ? nil : name, branch: branch, image: image, result: result, startedAt: startedAt, finishedAt: finishedAt, usage: usage)
    }
}

extension VMSample {
    /// At 95 % of its memory or more.
    var nearLimit: Bool { memLimitBytes > 0 && memUsedBytes * 100 >= memLimitBytes * 95 }
}

import Foundation
import RunnerWire
import Synchronization

/// Puts together everything that the menu bar and the overview show.
final class SnapshotMaker: Sendable {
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
    private let lastPast = Mutex<Past?>(nil)

    /// All that only changes with a job or with the date. To add it up is most
    /// of the work, and most snapshots are only about a new reading.
    private struct Past: Sendable {
        var changes: Int
        var repos: [Int64]
        var today: Date
        var timeZone: TimeZone
        var madeAt: Date
        /// When the first of the jobs becomes too old to count.
        var end: Date

        var tallies: [Int64: JobTally]
        var days: [Day]
        var daysOfRepo: [Int64: [Day]]
        var recent: [JobRow]
        var recentOfRepo: [Int64: [JobRow]]
        var measured: [JobRow]
    }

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

        let past = try past(of: repos.map(\.id), now)
        let repoStatuses = repos.map { repo in
            RepoStatus(
                id: repo.id, name: repo.fullName, takesJobs: repo.takesJobs,
                stats: past.tallies[repo.id, default: JobTally()].stats(days: Self.statsDays),
                days: past.daysOfRepo[repo.id] ?? [],
                recent: (past.recentOfRepo[repo.id] ?? []).map { $0.job(named: names) })
        }
        let all = past.tallies.values.reduce(into: JobTally()) { $0 += $1 }
        let settings = try store.runSettings()

        return Snapshot(
            now: now, version: version, machine: machine, startedAt: try store.lastStart(), slots: settings.maxVms,
            pause: state.pause, pausePattern: state.pausePattern, draining: state.draining, drainEndsAt: state.drainEndsAt,
            running: try running(state.running, names, now), mac: try macReading(now), history: try history(now),
            recent: past.recent.map { $0.job(named: names) },
            stats: all.stats(days: Self.statsDays), days: past.days, repos: repoStatuses, building: building,
            problems: problems, needs: needs, label: ready?.label, limitsHint: LimitsHint(after: past.measured, settings, on: machine))
    }

    private func past(of repos: [Int64], _ now: Date) throws -> Past {
        // Read first: a job that changes meanwhile only makes the next one new.
        let changes = try store.jobChanges()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        if let last = lastPast.withLock({ $0 }), last.changes == changes, last.repos == repos, last.today == today,
           last.timeZone == calendar.timeZone, last.madeAt <= now, now < last.end { return last }

        let start = now - .days(Self.statsDays)
        let (dates, counted) = try jobsPerDay(until: today, calendar)
        let new = Past(
            changes: changes, repos: repos, today: today, timeZone: calendar.timeZone, madeAt: now,
            end: try store.firstStart(since: start).map { $0 + .days(Self.statsDays) } ?? .distantFuture,
            tallies: try store.tallies(since: start), days: days(dates, counted),
            daysOfRepo: Dictionary(uniqueKeysWithValues: repos.map { id in (id, days(dates, counted.filter { $0.repoID == id })) }),
            recent: try store.finishedJobs(limit: Self.recentJobs),
            recentOfRepo: Dictionary(uniqueKeysWithValues: try repos.map { ($0, try store.finishedJobs(ofRepo: $0, limit: Self.jobsPerRepo)) }),
            measured: try store.jobs(JobQuery(measured: true), limit: LimitsHint.wantedJobs))
        lastPast.withLock { $0 = new }
        return new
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
    private func jobsPerDay(until today: Date, _ calendar: Calendar) throws -> (dates: [String], counted: [RepoDay]) {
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

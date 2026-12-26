import Foundation
import RunnerWire
import Testing
@testable import EngineFakes
@testable import RunnerEngine

@Suite(.timeLimit(.minutes(1))) struct SnapshotTests {
    let rig: ServingRig
    init() throws { rig = try ServingRig() }

    private func snapshot() async throws -> Snapshot { try await rig.snapshots.snapshot() }

    /// A VM of the engine that runs, as the scheduler sees it after a poll.
    private func runVM(_ name: String) {
        let at = rig.clock.now
        rig.containers.change { $0.vms.append(VM(name: name, startedAt: at)) }
    }

    @Test func anEmptyRunnerHasNothingToShow() async throws {
        let snapshot = try await snapshot()
        #expect(snapshot.running.isEmpty && snapshot.history.isEmpty && snapshot.recent.isEmpty && snapshot.repos.isEmpty)
        #expect(snapshot.mac == nil && snapshot.startedAt == nil && snapshot.drainEndsAt == nil && snapshot.label == nil)
        #expect(snapshot.days.count == 14 && snapshot.stats.total == 0 && snapshot.needs == .repo)
        #expect(snapshot.version == "1.2.3" && snapshot.machine.name == "Runner Mac" && snapshot.now == rig.clock.now)
    }

    @Test func theRunningJobsAndTheMacShowTheirNewestReadings() async throws {
        let now = rig.clock.now
        let app = try rig.repo("app")
        _ = try rig.store.startRun(at: now - .hours(1))
        let full = "gha-\(app)-1-aaaaaa", almost = "gha-99-1-bbbbbb", new = "gha-\(app)-2-cccccc"
        _ = try rig.store.startJob(
            NewJob(githubID: 1, repoID: app, runID: 7, workflow: "CI", branch: "main", vm: full, image: "ubuntu"), at: now - .minutes(5))
        let over = try rig.job(app, ago: .hours(1), "success")
        for name in [full, almost, new] { runVM(name) }
        _ = await rig.scheduler.poll()
        let at = now - .seconds(10)
        try rig.store.addSamples(
            host: HostSample(at: at, pressure: .warn, freePercent: 30, swapUsedBytes: 5, runningVMs: 2, cpuPercent: 60),
            vms: [
                VMSample(at: at, vm: full, memUsedBytes: 950, memLimitBytes: 1000, cpuPercent: 300),
                VMSample(at: at, vm: almost, memUsedBytes: 949, memLimitBytes: 1000, cpuPercent: 100),
            ])

        let snapshot = try await snapshot()
        #expect(snapshot.startedAt == now - .hours(1) && snapshot.slots == 2)
        let running = Dictionary(uniqueKeysWithValues: snapshot.running.map { ($0.vm, $0) })
        #expect(running.count == 3)
        let first = try #require(running[full]), second = try #require(running[almost]), third = try #require(running[new])
        #expect(first.jobId != nil && first.repoId == app && first.repo == "o/app" && first.workflow == "CI" && first.branch == "main")
        #expect(first.memUsedBytes == 950 && first.memLimitBytes == 1000 && first.cpuPercent == 300 && first.memWarning)
        #expect(second.jobId == nil && second.repo == "repo 99" && !second.memWarning)
        #expect(third.cpuPercent == nil && third.memLimitBytes == 0 && !third.memWarning)
        #expect(
            snapshot.mac == MacReading(at: at, cpuPercent: 60, memUsedPercent: 70, pressure: .warn, swapUsedBytes: 5, stale: false))
        // 400 % of a core is 50 % of 8 cores.
        #expect(snapshot.history.map(\.jobsCpuPercent) == [50] && snapshot.history.map(\.cpuPercent) == [60])
        #expect(snapshot.recent.map(\.id) == [over.id] && snapshot.recent.first?.finishedAt != nil)
    }

    @Test func oldReadingsDoNotCount() async throws {
        let app = try rig.repo("app")
        let at = rig.clock.now - .minutes(2), name = "gha-\(app)-1-aaaaaa"
        runVM(name)
        _ = await rig.scheduler.poll()
        try rig.store.addSamples(
            host: HostSample(at: at, pressure: .normal, freePercent: 30, swapUsedBytes: 0, runningVMs: 1, cpuPercent: nil),
            vms: [VMSample(at: at, vm: name, memUsedBytes: 99, memLimitBytes: 100, cpuPercent: nil)])
        let snapshot = try await snapshot()
        #expect(snapshot.mac?.stale == true && snapshot.mac?.cpuPercent == nil)
        #expect(snapshot.running.first?.memUsedBytes == 0 && snapshot.running.first?.memWarning == false)
    }

    /// The sums are kept until a job changes, so each kind of change has to
    /// reach the next snapshot.
    @Test func theSumsFollowTheJobs() async throws {
        let (app, web) = (try rig.repo("app"), try rig.repo("web"))
        #expect(try await snapshot().stats.total == 0)
        let id = try rig.store.startJob(
            NewJob(githubID: 1, repoID: app, runID: 7, workflow: "CI", branch: "main", vm: "a", image: "node"), at: rig.clock.now)
        #expect(try await snapshot().stats.running == 1)
        try rig.store.finishJob(id, at: rig.clock.now + 5, "success")
        var now = try await snapshot()
        #expect(now.stats.success == 1 && now.stats.running == 0 && now.recent.map(\.id) == [id] && now.days.last?.success == 1)
        try rig.store.correctJob(id, endedAt: rig.clock.now + 5, "failure")
        now = try await snapshot()
        #expect(now.stats.failure == 1 && now.stats.success == 0 && now.repos.first { $0.id == app }?.stats.failure == 1)
        _ = try rig.job(web, ago: .hours(1), "success")
        #expect(try await snapshot().stats.total == 2)
        try rig.store.deleteRepo(app)
        now = try await snapshot()
        #expect(now.stats.total == 1 && now.repos.map(\.id) == [web] && !now.recent.contains { $0.id == id })
    }

    /// Nothing changes but the time.
    @Test func theSumsFollowTheDate() async throws {
        let app = try rig.repo("app")
        _ = try rig.job(app, ago: .days(13), "success")
        _ = try rig.job(app, ago: .minutes(10), "success")
        #expect(try await snapshot().stats.total == 2)
        let today = try await snapshot().days.last?.date
        await rig.clock.advance(by: .days(1) + .hours(1))
        let later = try await snapshot()
        #expect(later.stats.total == 1 && later.days.last?.date != today && later.days.last?.success == 0)
    }

    @Test func aPauseShows() async throws {
        #expect(try await snapshot().pause == nil)
        let end = rig.clock.now + .hours(1)
        try await rig.scheduler.pause(until: end, everything: false)
        #expect(try await snapshot().pause == Pause(cause: .button, until: end))
    }

    @Test func jobsAreCountedByDayInTheTimeZoneOfTheMac() async throws {
        let app = try rig.repo("app")
        try rig.job(app, ago: .minutes(10), "success")
        try rig.job(app, ago: .hours(1), "failure")
        try rig.job(app, ago: .hours(2), "cancelled")
        try rig.job(app, ago: .hours(3), "skipped")
        try rig.job(app)
        try rig.job(app, ago: .days(13), "success")
        try rig.job(app, ago: .days(20), "success")

        let snapshot = try await snapshot()
        #expect(snapshot.stats == JobStats(days: 14, total: 6, success: 2, failure: 1, stopped: 1, other: 1, running: 1, avgSeconds: 60))
        #expect(snapshot.days.map(\.date) == (1...14).map { "2026-11-\($0 < 10 ? "0" : "")\($0)" })
        #expect(snapshot.days[13] == Day(date: "2026-11-14", success: 1, failure: 0, other: 1))
        #expect(snapshot.days[12] == Day(date: "2026-11-13", success: 0, failure: 1, other: 2))
        #expect(snapshot.days[0].success == 1)
    }

    @Test func eachRepositoryShowsHowItRuns() async throws {
        let ready = try rig.repo("ready", token: try rig.token("main"))
        let quiet = try rig.repo("quiet")
        for i in 0..<11 { try rig.job(ready, ago: .hours(20 - i), "success") }
        let last = try rig.job(ready, ago: .seconds(61), "failure")
        try rig.job(ready)

        let repos = try await snapshot().repos
        let busy = try #require(repos.first), idle = try #require(repos.last)
        #expect(repos.count == 2 && busy.id == ready && busy.name == "o/ready" && busy.takesJobs)
        #expect(busy.stats == JobStats(days: 14, total: 13, success: 11, failure: 1, stopped: 0, other: 0, running: 1, avgSeconds: 60))
        #expect(busy.recent.count == 10 && busy.recent.first?.id == last.id && busy.recent.first?.repo == "o/ready")
        #expect(busy.days.count == 14 && busy.days[13].failure == 1 && busy.days[12].success + busy.days[13].success == 11)
        #expect(idle.id == quiet && !idle.takesJobs && idle.stats.total == 0 && idle.days.count == 14 && idle.recent.isEmpty)
    }

    @Test func theNextStepOfTheSetupIsNamed() async throws {
        let token = try rig.token("work")
        let id = try rig.repo("app")
        func change(token: Int64, enabled: Bool, label: String = "mac") throws {
            try rig.store.updateRepo(
                id, RepoSettings(owner: "o", name: "app", label: label, tokenId: token, imageId: try rig.imageID, enabled: enabled))
        }
        var shown = try await snapshot()
        #expect(shown.needs == .token && shown.label == nil)
        try change(token: token, enabled: false)
        #expect(try await snapshot().needs == .switch)
        try change(token: token, enabled: true, label: "mini")
        shown = try await snapshot()
        #expect(shown.label == "mini")
    }

    @Test func aRunnerWithoutABuiltImageSaysSo() async throws {
        try rig.repo("app", token: try rig.token("work"))
        #expect(try await snapshot().needs == .image)
        let release = Gate()
        rig.containers.hooks[.build] = { await release.wait() }
        _ = try await rig.images.startBuild(of: try rig.imageID)
        let building = try await snapshot()
        #expect(building.building && building.needs == nil)
        release.open()
        try await eventually { try await !snapshot().building }
        #expect(try await snapshot().needs == nil)
    }

    /// The problem of the scheduler comes before those of the alerts.
    @Test func whatKeepsJobsFromStartingIsShown() async throws {
        rig.containers.hooks[.list] = { throw ContainerError.failed("down") }
        _ = await rig.scheduler.poll()
        _ = await rig.scheduler.poll()
        #expect(try await snapshot().problems.first?.kind == .containerDown)
    }
}

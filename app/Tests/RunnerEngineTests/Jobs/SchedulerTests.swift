import Foundation
import RunnerWire
import Synchronization
import Testing

@testable import EngineFakes
@testable import RunnerEngine

private let goodToken = "ghp_good"

/// A scheduler with an empty database and one token, on a Mac whose GitHub
/// and VMs are fakes.
private final class Bench: Sendable {
    let store: Store
    let vault = FakeVault()
    let github = FakeGitHub()
    let clock = FakeClock(t0)
    let secrets: Secrets
    let checks: TokenChecks
    let containers: FakeContainers
    let scheduler: Scheduler
    let token: Int64

    init(slots: Int = 2) throws {
        store = try .empty()
        secrets = Secrets(store: store, vault: vault, clock: clock)
        checks = TokenChecks(store: store, secrets: secrets, github: github, clock: clock)
        containers = FakeContainers(clock: clock, images: ["gh-runner-image:1"])
        scheduler = Scheduler(
            store: store, secrets: secrets, checks: checks, github: github, containers: containers, clock: clock, timeZone: .gmt)
        token = try store.addToken(name: "main", at: t0)
        try vault.keep(goodToken, for: token, in: store)
        try setSlots(slots)
    }

    /// The engine after a restart: the same database and the same VMs.
    func restarted() -> Scheduler {
        Scheduler(store: store, secrets: secrets, checks: checks, github: github, containers: containers, clock: clock, timeZone: .gmt)
    }

    func setSlots(_ count: Int) throws { try store.save(RunSettings(maxVms: count)) }
    func take(only pattern: String) throws { try store.save(RunSettings(maxVms: 5, jobPattern: pattern)) }
    func take(allBut pattern: String) throws { try store.save(RunSettings(maxVms: 5, jobPattern: pattern, leavesMatches: true)) }

    func addRepo(_ name: String = "app", _ change: (inout RepoSettings) -> Void = { _ in }) throws -> Int64 {
        var settings = RepoSettings(owner: "o", name: name, label: "mac-mini", tokenId: token, imageId: 1)
        change(&settings)
        return try store.addRepo(settings, at: t0)
    }

    func change(_ repo: Int64, _ change: (inout RepoSettings) -> Void) throws {
        var settings = try store.repo(repo).settings
        change(&settings)
        try store.updateRepo(repo, settings)
    }

    /// An image that a job can ask for. It still has to be built.
    func addImage(_ name: String) throws -> ImageRow {
        try store.image(store.addImage(ImageRecipe(name: name, baseImage: "debian:12"), at: t0))
    }

    func build(_ image: ImageRow) {
        let built = BuiltImage(tag: image.tag, digest: "digest", createdAt: t0)
        containers.change { $0.images.append(built) }
    }

    func queue(_ ids: ClosedRange<Int64>, in repo: String = "o/app") { for id in ids { github.queue(id, in: repo) } }
    func queue(_ id: Int64, in repo: String = "o/app") { github.queue(id, in: repo) }

    /// One poll, and the time until the next one.
    func poll(times: Int = 1) async {
        for _ in 0..<times {
            _ = await scheduler.poll()
            clock.advance(by: .seconds(15))
        }
    }

    var vms: [JobVM] { containers.now.vms.compactMap(JobVM.init) }

    /// The runners in the VMs take their jobs.
    func takeJobs() { for vm in vms { github.report(JobReport(state: .running, steps: []), for: vm.job!.githubID) } }

    /// The job of a VM ends, and the VM with it.
    func finish(_ vm: JobVM, _ conclusion: Conclusion = "success", at end: Date? = nil) {
        github.finish(vm.job!.githubID, conclusion, at: end)
        containers.end(vm.name)
    }

    /// The jobs that got a VM, in order, like "app:7".
    func started() throws -> [String] {
        try containers.now.started.map { spec in
            let job = try #require(JobVM(VM(name: spec.name, startedAt: t0))?.job)
            return "\(try store.repo(job.repoID).settings.name):\(job.githubID)"
        }
    }

    func job(_ id: Int64, of repo: Int64) throws -> JobRow { try #require(try store.job(repoID: repo, githubID: id)) }

    /// The texts of the events of these kinds, the oldest first.
    func events(_ kinds: EventKind...) throws -> [String] {
        try store.events(limit: 100).filter { kinds.contains($0.kind) }.map(\.text).reversed()
    }

    var problems: [Problem.Kind] { get async { await scheduler.state.problems.map(\.kind) } }

    /// Starts one job, lets its runner take it, and returns its row.
    func running(_ id: Int64, of repo: Int64) async throws -> JobRow {
        queue(id)
        await poll()
        takeJobs()
        return try job(id, of: repo)
    }
}

@Suite struct SchedulerStartTests {
    @Test func aJobGetsAVMWithTheSettings() async throws {
        let bench = try Bench()
        try bench.store.save(RunSettings(maxVms: 2, memory: "3584m", cpus: 6))
        let repo = try bench.addRepo { $0.label = "big" }
        bench.github.queue(7, in: "o/app", branch: "dev", labels: ["self-hosted", "big"])
        await bench.poll()

        let spec = try #require(bench.containers.now.started.first)
        #expect(spec == VMSpec(name: spec.name, image: "gh-runner-image:1", memory: "3584m", cpus: 6, jitConfig: "jit-for-\(spec.name)"))
        #expect(spec.name.hasPrefix("gha-\(repo)-7-"))
        let labels = ["self-hosted", "linux", "arm64", "big"]
        #expect(bench.github.now.runners == [.init(repo: "o/app", name: spec.name, labels: labels, token: goodToken)])

        let job = try bench.job(7, of: repo)
        #expect([job.workflow, job.branch, job.vm, job.image] == ["CI", "dev", spec.name, "ubuntu"])
        #expect(job.runID == 70 && job.startedAt == t0 && job.finishedAt == nil)
        let state = await bench.scheduler.state
        #expect(state.running.map(\.job) == [JobKey(repoID: repo, githubID: 7)])
        #expect(try bench.events(.vm) == ["CI of o/app started"])
    }

    @Test func jobsThatAreNotForThisMacGetNoVM() async throws {
        let bench = try Bench(slots: 4)
        _ = try bench.addRepo("a")
        bench.github.queue(1, in: "o/a", labels: ["ubuntu-latest"])
        _ = try bench.addRepo("off") { $0.enabled = false }
        bench.queue(2, in: "o/off")
        _ = try bench.addRepo("none") { $0.tokenId = 0 }
        bench.queue(3, in: "o/none")
        let withoutFile = try bench.store.addToken(name: "no file", at: t0)
        _ = try bench.addRepo("nofile") { $0.tokenId = withoutFile }
        bench.queue(4, in: "o/nofile")
        await bench.poll()
        #expect(try bench.started() == [])
    }

    @Test func noMoreVMsThanPlaces() async throws {
        let bench = try Bench(slots: 2)
        _ = try bench.addRepo()
        bench.queue(1...5)
        bench.containers.change { $0.vms.append(VM(name: "somebody-elses", startedAt: t0)) }
        await bench.poll()
        bench.takeJobs()
        await bench.poll()
        #expect(try bench.started() == ["app:1", "app:2"])

        bench.finish(bench.vms[0])
        await bench.poll()
        #expect(try bench.started() == ["app:1", "app:2", "app:3"])

        try bench.setSlots(4)
        bench.takeJobs()
        await bench.poll()
        #expect(try bench.started().count == 5)
    }

    @Test func repositoriesTakeTurns() async throws {
        let bench = try Bench(slots: 2)
        for (name, ids) in [("a", 11...14), ("b", 21...24), ("c", 31...34)] as [(String, ClosedRange<Int64>)] {
            _ = try bench.addRepo(name)
            bench.queue(ids, in: "o/\(name)")
        }
        for _ in 0..<3 {
            await bench.poll()
            for vm in bench.vms { bench.finish(vm) }
        }
        #expect(try bench.started() == ["a:11", "b:21", "b:22", "c:31", "c:32", "a:12"])
    }

    @Test func freePlacesGoAroundUntilNoJobWaits() async throws {
        let bench = try Bench(slots: 5)
        _ = try (bench.addRepo("x"), bench.addRepo("y"))
        bench.queue(1...4, in: "o/x")
        bench.queue(5, in: "o/y")
        await bench.poll()
        #expect(try bench.started() == ["x:1", "y:5", "x:2", "x:3", "x:4"])
    }

    @Test func aJobGetsOneVMWhileGitHubStillCallsItQueued() async throws {
        let bench = try Bench(slots: 3)
        _ = try bench.addRepo()
        bench.queue(1)
        await bench.poll(times: 3)
        #expect(try bench.started() == ["app:1"])
    }

    @Test func aVMCountsEvenWhenItsRowIsClosed() async throws {
        let bench = try Bench(slots: 3)
        let repo = try bench.addRepo()
        bench.queue(1)
        await bench.poll()
        try bench.store.finishJob(try bench.job(1, of: repo).id, at: t0, .unknown)
        await bench.poll()
        #expect(try bench.started() == ["app:1"])
    }

    @Test func aJobThatNoRunnerTookStartsAgainInItsRow() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo()
        bench.queue(1)
        await bench.poll()
        let first = try bench.job(1, of: repo)
        bench.clock.advance(by: .minutes(1))
        bench.containers.end(first.vm)
        await bench.poll()
        let second = try bench.job(1, of: repo)
        #expect(second.id == first.id && second.vm != first.vm && second.finishedAt == nil)
        #expect(try bench.started().count == 2)
    }

    @Test func aJobWhoseVMKeepsStoppingRests() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(9)
        await bench.poll()
        for _ in 0..<3 {
            bench.containers.end(bench.vms[0].name)
            _ = await bench.scheduler.poll()
            bench.clock.advance(by: .seconds(5))
        }
        #expect(try bench.started().count == 3)
        #expect(
            try bench.events(.vmFailed) == ["the VM of job 9 of o/app ended within 20 seconds, 3 times in a row, so the job waits for 10 minutes"])
        #expect(try bench.job(9, of: repo).result == .unknown)

        bench.clock.advance(by: .minutes(9))
        _ = await bench.scheduler.poll()
        #expect(try bench.started().count == 3)
        let problem = try #require(await bench.scheduler.state.problems.first)
        #expect(problem.kind == .vmStops && problem.text.hasPrefix("The VM for a job of o/app stopped right after its start, 3 times."))
        bench.clock.advance(by: .minutes(1))
        _ = await bench.scheduler.poll()
        #expect(try bench.started().count == 4)
        #expect(await bench.problems == [], "it has another chance")
    }

    @Test func aVMThatRanForAWhileDidNotCrash() async throws {
        let bench = try Bench(slots: 1)
        _ = try bench.addRepo()
        bench.queue(9)
        for _ in 0..<4 {
            await bench.poll(times: 3)
            bench.containers.end(bench.vms[0].name)
        }
        await bench.poll()
        #expect(try bench.started().count == 5)
        #expect(try bench.events(.vmFailed) == [])
    }
}

@Suite struct SchedulerEndTests {
    @Test func aJobEndsAsGitHubSays() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        bench.takeJobs()
        let vms = bench.vms
        bench.finish(vms[0], "failure", at: t0 + .minutes(3))
        await bench.poll()
        let first = try bench.job(1, of: repo)
        #expect(first.result == .failure && first.finishedAt == t0 + .minutes(3))

        // The VM is gone, but GitHub does not know the result yet.
        bench.containers.end(vms[1].name)
        await bench.poll(times: 2)
        #expect(try bench.job(2, of: repo).finishedAt == nil)
        bench.github.finish(2, "cancelled")
        let now = bench.clock.now
        await bench.poll()
        let second = try bench.job(2, of: repo)
        #expect(second.result == .stopped && second.finishedAt == now)
        #expect(
            try bench.events(.vm) == ["CI of o/app started", "CI of o/app started", "CI of o/app failed", "CI of o/app was stopped"])
    }

    @Test func aResultThatNeverComesIsUnknown() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo()
        _ = try await bench.running(1, of: repo)
        bench.containers.end(bench.vms[0].name)
        await bench.poll(times: 4)
        #expect(try bench.job(1, of: repo).finishedAt == nil)
        await bench.poll()
        #expect(try bench.job(1, of: repo).result == .unknown)
        #expect(try bench.events(.vm).last == "CI of o/app ended without a result")
    }

    /// GitHub gives a job to any runner with its labels.
    @Test func aJobThatRunsInTheVMOfAnotherStaysOpen() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        let (first, second) = (try bench.job(1, of: repo).vm, try bench.job(2, of: repo).vm)
        bench.github.report(JobReport(state: .running, steps: [], runner: second), for: 1)
        bench.github.finish(2, "success")
        bench.containers.end(first)
        await bench.poll(times: 2)
        // Each one is now in the VM that it ran in, so the other one is over.
        #expect(try bench.job(1, of: repo).vm == second && bench.job(2, of: repo).vm == first)
        #expect(try bench.job(2, of: repo).result == .success)
        let vm = try #require(await bench.scheduler.state.running.first)
        #expect(try bench.store.job(in: vm)?.githubID == 1)
        await bench.poll(times: 20)
        #expect(try bench.job(1, of: repo).finishedAt == nil)

        bench.github.finish(1, "failure")
        bench.containers.end(second)
        await bench.poll()
        #expect(try bench.job(1, of: repo).result == .failure)
    }

    @Test func twoJobsThatChangedPlacesCanEndTogether() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        let (first, second) = (try bench.job(1, of: repo).vm, try bench.job(2, of: repo).vm)
        for (id, vm) in [(1, second), (2, first)] as [(Int64, String)] {
            bench.github.report(JobReport(state: .over("success", at: nil), steps: [], runner: vm), for: id)
            bench.containers.end(vm)
        }
        await bench.poll()
        #expect(try bench.job(1, of: repo).vm == second && bench.job(2, of: repo).vm == first)
        #expect(try bench.store.openJobs().isEmpty)
    }

    @Test func aRestartFindsTheVMsAgain() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        bench.takeJobs()
        let vm = bench.vms[0]

        let next = bench.restarted()
        _ = await next.poll()
        #expect(try bench.started() == ["app:1"])
        #expect(await next.state.running == [vm])
        #expect(await !next.isIdle())

        bench.finish(vm)
        _ = await next.poll()
        #expect(try bench.job(1, of: repo).result == .success)
        #expect(try bench.started() == ["app:1", "app:2"])
    }

    @Test func aVMWithAnUnknownNameTakesAPlace() async throws {
        let bench = try Bench(slots: 1)
        _ = try bench.addRepo()
        bench.queue(1)
        bench.containers.change { $0.vms.append(VM(name: "gha-123-4567", startedAt: t0)) }
        await bench.poll()
        #expect(try bench.started() == [])
        #expect(await bench.scheduler.state.running.map(\.job) == [nil])
    }

    @Test func idleMeansNoVM() async throws {
        let bench = try Bench(slots: 1)
        _ = try bench.addRepo()
        #expect(await bench.scheduler.isIdle())
        bench.queue(1)
        await bench.poll()
        #expect(await !bench.scheduler.isIdle())
        // The last poll counts while the tool does not answer.
        bench.containers.hooks[.list] = { throw ContainerError.failed("XPC connection error") }
        #expect(await !bench.scheduler.isIdle())
        bench.containers.hooks[.list] = nil
        bench.containers.end(bench.vms[0].name)
        #expect(await bench.scheduler.isIdle())
    }
}

/// `t0` is a Friday, 08:00.
@Suite struct SchedulerPauseTests {
    @Test func aPauseHoldsNewJobsAndCountsThem() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo()
        _ = try await bench.running(1, of: repo)
        let end = t0 + .hours(1)
        try await bench.scheduler.pause(until: end, everything: false)
        bench.queue(2...3)
        bench.github.queue(4, in: "o/app", labels: ["macos-latest"])
        await bench.poll()
        #expect(await bench.scheduler.state.pause == Pause(cause: .button, until: end, waiting: 2), "also while no place is free")

        bench.finish(bench.vms[0])
        await bench.poll()
        #expect(try bench.started() == ["app:1"])
        #expect(try bench.job(1, of: repo).result == .success)

        try await bench.scheduler.resume()
        #expect(await bench.scheduler.state.pause == nil)
        await bench.poll()
        #expect(try bench.started() == ["app:1", "app:2"])
        #expect(try bench.events(.setup) == ["new jobs wait until \(end.time(in: .gmt))", "new jobs start again"])
    }

    @Test func aPauseSurvivesARestartAndEndsOnItsOwn() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        try await bench.scheduler.pause(until: t0 + .minutes(1), everything: false)
        let next = bench.restarted()
        #expect(await next.poll() == .seconds(15))
        bench.clock.advance(by: .seconds(50))
        #expect(await next.poll() == .seconds(11), "looks again right after the end")
        #expect(try bench.started() == [])
        bench.clock.advance(by: .seconds(11))
        _ = await next.poll()
        #expect(try bench.started() == ["app:1"])
        #expect(await next.state.pause == nil)
    }

    @Test func aPauseIsOverAtItsEndAlsoBetweenTwoLooks() async throws {
        let bench = try Bench()
        try await bench.scheduler.pause(until: t0 + .minutes(1), everything: false)
        bench.clock.advance(by: .minutes(1))
        #expect(await bench.scheduler.state.pause == nil)
        await #expect(throws: Invalid("This time is over. Choose a later one.")) {
            try await bench.scheduler.pause(until: t0 + .minutes(1), everything: false)
        }
    }

    @Test func theLoopLooksAtOnceWhenAPauseEnds() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        try await bench.scheduler.pause(until: nil, everything: false)
        let loop = Task { await bench.scheduler.run() }
        try await eventually { bench.clock.sleepers == 1 }
        #expect(try bench.started() == [])
        try await bench.scheduler.resume()
        try await eventually { try bench.started() == ["app:1"] }
        loop.cancel()
        await loop.value
    }

    @Test func aPauseThatBeginsDuringAPollStopsItsOtherStarts() async throws {
        let bench = try Bench(slots: 3)
        _ = try bench.addRepo()
        bench.queue(1...3)
        let reached = Gate(), release = Gate()
        bench.containers.hooks[.run] = {
            reached.open()
            await release.wait()
        }
        let poll = Task { await bench.poll() }
        await reached.wait()
        try await bench.scheduler.pause(until: nil, everything: false)
        release.open()
        await poll.value
        #expect(try bench.started() == ["app:1"])
    }

    @Test func thePauseHoursHoldUntilSomeoneResumes() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        var rule = PauseRule(usesHours: true, hours: PauseHours(days: [.friday], start: 7 * 60, end: 6 * 60))
        try await bench.scheduler.save(rule)
        await bench.poll()
        #expect(await bench.scheduler.state.pause == Pause(cause: .hours, until: t0 + .hours(22), waiting: 1))
        #expect(try bench.events(.setup) == ["new jobs wait until \((t0 + .hours(22)).time(seenFrom: t0, in: .gmt))"])
        try await bench.scheduler.resume()
        await bench.poll()
        #expect(try bench.started() == ["app:1"])

        rule.pattern = "e2e"
        try await bench.scheduler.save(rule)
        #expect(await bench.scheduler.state.pause == nil)
        rule.hours.end = 12 * 60
        try await bench.scheduler.save(rule)
        #expect(await bench.scheduler.state.pause?.until == t0 + .hours(4), "new hours hold at once")
    }

    @Test func aPatternHoldsOnlyItsJobs() async throws {
        let bench = try Bench(slots: 5)
        _ = try bench.addRepo("app")
        _ = try bench.addRepo("e2e")
        bench.queue(1, in: "o/app")
        bench.queue(2, in: "o/e2e")
        try await bench.scheduler.save(PauseRule(pattern: "E2E"))
        try await bench.scheduler.pause(until: nil, everything: false)
        await bench.poll()
        #expect(try bench.started() == ["app:1"])
        #expect(await bench.scheduler.state.pause == Pause(cause: .button, only: "E2E", waiting: 1))
        #expect(try bench.events(.setup).last == "new jobs that match “E2E” wait until someone resumes")

        try await bench.scheduler.pause(until: nil, everything: true)
        bench.queue(3, in: "o/app")
        await bench.poll()
        #expect(try bench.started() == ["app:1"])
        #expect(await bench.scheduler.state.pause == Pause(cause: .button, waiting: 2))
    }

    /// GitHub would give the VM of the other job to the one that waits.
    @Test func aJobWaitsBehindOneThatHasItsLabels() async throws {
        let bench = try Bench(slots: 5)
        bench.build(try bench.addImage("node"))
        _ = try bench.addRepo("app")
        _ = try bench.addRepo("web")
        bench.github.queue(1, in: "o/app", workflow: "Nightly", labels: ["self-hosted", "Mac-Mini"])
        bench.queue(2, in: "o/app")
        bench.github.queue(3, in: "o/app", labels: ["mac-mini-node"])
        bench.queue(4, in: "o/web")
        try await bench.scheduler.save(PauseRule(pattern: "nightly"))
        try await bench.scheduler.pause(until: nil, everything: false)
        await bench.poll()
        #expect(try bench.started().sorted() == ["app:3", "web:4"])
        #expect(await bench.scheduler.state.pause == Pause(cause: .button, only: "nightly", waiting: 2, behind: 1))
    }

    // MARK: Which jobs this Mac takes

    @Test func thisMacTakesOnlyTheJobsOfItsPattern() async throws {
        let bench = try Bench()
        _ = try bench.addRepo("app")
        _ = try bench.addRepo("e2e")
        try bench.take(only: "E2E")
        bench.queue(1...2, in: "o/app")
        bench.queue(3, in: "o/e2e")
        await bench.poll(times: 2)
        #expect(try bench.started() == ["e2e:3"])
        #expect(await bench.scheduler.state.problems.isEmpty, "this is what the user wants")
        try bench.take(only: "")
        await bench.poll()
        #expect(try bench.started().sorted() == ["app:1", "app:2", "e2e:3"])
    }

    @Test func thisMacTakesAllJobsButThoseOfItsPattern() async throws {
        let bench = try Bench()
        for name in ["app", "e2e", "web"] { _ = try bench.addRepo(name) }
        try bench.take(allBut: "e2e|web")
        bench.queue(1...2, in: "o/app")
        bench.queue(3, in: "o/e2e")
        bench.queue(4, in: "o/web")
        await bench.poll(times: 2)
        #expect(try bench.started().sorted() == ["app:1", "app:2"])
        #expect(await bench.scheduler.state.problems.isEmpty)
    }

    @Test func aJobThatIsNotTakenNeverGetsTheVMOfAnother() async throws {
        let bench = try Bench()
        bench.build(try bench.addImage("node"))
        let repo = try bench.addRepo("app")
        try bench.take(only: "nightly")
        bench.queue(1, in: "o/app")
        for id: Int64 in 2...3 { bench.github.queue(id, in: "o/app", workflow: "Nightly", labels: ["mac-mini"]) }
        bench.github.queue(4, in: "o/app", workflow: "Nightly", labels: ["mac-mini-node"])
        await bench.poll()
        #expect(try bench.started() == ["app:4"])
        #expect(await bench.scheduler.state.problems.isEmpty, "another runner may take it in a moment")
        await bench.poll()
        let problems = await bench.scheduler.state.problems
        #expect(problems.map(\.kind) == [.jobsBehind] && problems.first?.about == repo && problems.first?.level == .warning)
        #expect(problems.first?.text.hasPrefix("2 jobs of o/app could start here") == true)

        bench.github.report(JobReport(state: .running, steps: []), for: 1)
        await bench.poll()
        #expect(try bench.started().sorted() == ["app:2", "app:3", "app:4"])
        #expect(await bench.scheduler.state.problems.isEmpty)
    }

    @Test func aJobFromAForkRunsOnlyWhenGitHubAskedFirst() async throws {
        let bench = try Bench(slots: 5)
        let repo = try bench.addRepo("app")
        bench.github.queue(1, in: "o/app", from: .fork(startedAt: bench.clock.now))
        bench.github.queue(2, in: "o/app", from: .forkUnasked)
        await bench.poll(times: 2)
        #expect(try bench.started().isEmpty)
        #expect(await bench.scheduler.state.problems.isEmpty, "nothing else waits")
        bench.github.report(JobReport(state: .running, steps: []), for: 2)

        bench.github.change { $0.approvedRepos = ["o/app"] }
        await bench.poll(times: 2)
        #expect(try bench.started().isEmpty, "nobody said yes to a job that was in line before")
        let problems = await bench.scheduler.state.problems
        #expect(problems.map(\.kind) == [.forkInLine] && problems.first?.about == repo)

        bench.github.finish(1, .cancelled)
        bench.github.queue(3, in: "o/app", from: .fork(startedAt: bench.clock.now))
        await bench.poll()
        #expect(try bench.started() == ["app:3"])
        #expect(await bench.scheduler.state.problems.isEmpty)
    }

    /// The setting can go off and on again, and the engine can stop between.
    @Test func whatGitHubAskedAboutCountsFromTheLastTimeItWasTurnedOn() async throws {
        let bench = try Bench(slots: 5)
        let repo = try bench.addRepo("app")
        bench.github.change { ($0.publicRepos, $0.approvedRepos) = (["o/app"], ["o/app"]) }
        await bench.checks.checkDue()
        bench.clock.advance(by: .seconds(60))
        bench.github.queue(1, in: "o/app", from: .fork(startedAt: bench.clock.now))
        _ = await bench.restarted().poll()
        #expect(try bench.started() == ["app:1"], "the check of the token saw the setting before")

        bench.github.change { $0.approvedRepos = [] }
        bench.github.queue(2, in: "o/app", labels: ["mac-mini"], from: .fork(startedAt: bench.clock.now))
        await bench.poll()
        try await bench.checks.requireApproval(in: bench.store.repo(repo), token: bench.token)
        await bench.poll(times: 2)
        #expect(try bench.started() == ["app:1"])

        bench.github.finish(2, .cancelled)
        bench.github.queue(3, in: "o/app", from: .fork(startedAt: bench.clock.now))
        try bench.change(repo) { $0.name = "other" }
        try bench.change(repo) { $0.name = "app" }
        await bench.poll()
        #expect(try bench.started() == ["app:1"], "it was another repository meanwhile")
    }

    /// A pull request can write any label into a workflow, so also those that
    /// every runner has.
    @Test(arguments: [["self-hosted", "mac-mini"], ["Self-Hosted"], ["mac-mini-node"], ["ubuntu-latest"]])
    func aJobFromAForkNeverGetsTheVMOfAnother(labels: [String]) async throws {
        let bench = try Bench(slots: 5)
        let repo = try bench.addRepo("app")
        bench.queue(1, in: "o/app")
        bench.github.queue(2, in: "o/app", labels: labels, from: .forkUnasked)
        await bench.poll(times: 2)
        let isInTheWay = labels.first != "ubuntu-latest" && labels.first != "mac-mini-node"
        #expect(try bench.started() == (isInTheWay ? [] : ["app:1"]))
        let problems = await bench.scheduler.state.problems
        #expect(problems.map(\.kind) == (isInTheWay ? [.forkInLine] : []) && problems.allSatisfy { $0.about == repo })
        bench.github.finish(2, .cancelled)
        await bench.poll()
        #expect(try bench.started() == ["app:1"])
        #expect(await bench.scheduler.state.problems.isEmpty)
    }

    @Test func noJobFromAForkRunsWhileGitHubDoesNotSayWhetherItAsks() async throws {
        let bench = try Bench(slots: 5)
        _ = try bench.addRepo("app")
        bench.github.change { $0.approvedRepos = ["o/app"] }
        bench.github.hooks[.requiresApproval] = { throw GitHubError.unreachable("no network") }
        bench.github.queue(1, in: "o/app", from: .fork(startedAt: t0 + .seconds(60)))
        bench.queue(2, in: "o/app")
        await bench.poll(times: 2)
        #expect(try bench.started().isEmpty)
        #expect(await bench.scheduler.state.problems.map(\.kind) == [.githubDown])
    }

    @Test func aPauseCountsOnlyWhatThisMacTakes() async throws {
        let bench = try Bench()
        _ = try bench.addRepo("app")
        _ = try bench.addRepo("e2e")
        try bench.take(only: "e2e|api")
        bench.queue(1...2, in: "o/app")
        bench.queue(3, in: "o/e2e")
        try await bench.scheduler.pause(until: nil, everything: false)
        await bench.poll()
        #expect(try bench.started().isEmpty)
        #expect(await bench.scheduler.state.pause == Pause(cause: .button, waiting: 1))
    }

    private enum Use: CaseIterable { case takes, leaves, pauses }

    /// The check of a new pattern cannot know every name that someone pushes.
    @Test(arguments: Use.allCases, [String(repeating: "α", count: 60) + "!", String(repeating: "x", count: 5000)])
    private func aJobThatNobodyCanSearchDoesNotStart(use: Use, workflow: String) async throws {
        let slow = #"^(\p{Greek}+)+$"#
        let bench = try Bench(slots: 5)
        _ = try bench.addRepo("app")
        bench.queue(1, in: "o/app")
        bench.github.queue(2, in: "o/app", workflow: workflow)
        switch use {
        case .takes: try bench.take(only: slow)
        case .leaves: try bench.take(allBut: slow)
        case .pauses:
            try await bench.scheduler.save(PauseRule(pattern: slow))
            try await bench.scheduler.pause(until: nil, everything: false)
        }
        await bench.poll(times: 2)
        #expect(try bench.started().isEmpty)
        let state = await bench.scheduler.state
        #expect(state.pause == (use == .pauses ? Pause(cause: .button, only: slow, waiting: 2, behind: 1) : nil))
        #expect(state.problems.map(\.kind) == (use == .pauses ? [] : [.patternSlow]))
    }

    /// For example after someone wrote into the database by hand.
    @Test(arguments: Use.allCases, ["(", "e2e|", "e2e\n"])
    private func aBrokenPatternStartsNothing(use: Use, pattern: String) async throws {
        let bench = try Bench()
        _ = try bench.addRepo("e2e")
        bench.queue(1, in: "o/e2e")
        if use == .pauses {
            try bench.store.save(PausePlan(choice: .paused(until: nil, everything: false), rule: PauseRule(pattern: pattern)))
        } else {
            if use == .leaves { try bench.take(allBut: "web") }
            _ = try bench.store.use { try $0.run("INSERT OR REPLACE INTO settings (key, value) VALUES ('run.job_pattern', ?)", pattern) }
        }
        await bench.poll()
        #expect(try bench.started().isEmpty)
    }

    @Test func aNewPatternCountsAlsoForAPollThatIsUnderWay() async throws {
        let bench = try Bench(slots: 5)
        _ = try bench.addRepo("app")
        bench.queue(1, in: "o/app")
        bench.github.hooks[.queuedJobs(of: "o/app")] = { try bench.take(only: "e2e") }
        await bench.poll()
        #expect(try bench.started().isEmpty)
    }

    @Test func aRepositoryThatIsOffNoLongerCounts() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        try await bench.scheduler.pause(until: nil, everything: false)
        await bench.poll()
        bench.github.hooks[.queuedJobs(of: "o/app")] = { throw GitHubError.unreachable("no route") }
        await bench.poll()
        #expect(await bench.scheduler.state.pause?.waiting == 2, "one failed look says nothing")
        try bench.change(repo) { $0.enabled = false }
        await bench.poll()
        #expect(await bench.scheduler.state.pause?.waiting == 0)
    }

    @Test func workWithoutStartsLeavesTheRunningJobsAlone() async throws {
        let bench = try Bench(slots: 3)
        let repo = try bench.addRepo()
        _ = try await bench.running(1, of: repo)
        bench.queue(2)

        try await bench.scheduler.withoutStarts {
            await bench.scheduler.withoutStarts { await bench.poll() }
            await bench.poll()
            let started = try bench.started()
            #expect(started == ["app:1"] && bench.vms.count == 1)
        }
        await bench.poll()
        #expect(try bench.started() == ["app:1", "app:2"])
    }

    @Test func workWithoutStartsThatBeginsDuringAPollStopsItsOtherStarts() async throws {
        let bench = try Bench(slots: 3)
        _ = try bench.addRepo()
        bench.queue(1...3)
        let reached = Gate(), release = Gate()
        bench.containers.hooks[.run] = {
            reached.open()
            await release.wait()
        }
        let poll = Task { await bench.poll() }
        await reached.wait()
        await bench.scheduler.withoutStarts {
            release.open()
            await poll.value
        }
        #expect(try bench.started() == ["app:1"])
    }
}

@Suite struct SchedulerTokenTests {
    @Test func aRefusedTokenLeavesItsRepositoryAlone() async throws {
        let bench = try Bench()
        let old = try bench.store.addToken(name: "old", at: t0)
        try bench.vault.keep("ghp_old", for: old, in: bench.store)
        _ = try bench.addRepo("app") { $0.tokenId = old }
        _ = try bench.addRepo("ok")
        bench.queue(1, in: "o/app")
        bench.queue(2, in: "o/ok")
        bench.github.hooks[.queuedJobs(of: "o/app")] = { throw GitHubError.tokenRefused }
        await bench.poll(times: 2)
        #expect(try bench.started() == ["ok:2"])
        #expect(try bench.store.tokens().first { $0.id == old }?.status == .rejected)
        #expect(try bench.events(.token) == ["GitHub rejected the token for o/app"])

        bench.clock.advance(by: .minutes(15))
        await bench.poll()
        #expect(try bench.events(.token).count == 2)

        // A check that works ends the wait at once.
        bench.github.hooks[.queuedJobs(of: "o/app")] = nil
        await bench.poll()
        #expect(try bench.started() == ["ok:2"])
        _ = try await bench.checks.check(old)
        await bench.poll()
        #expect(try bench.started() == ["ok:2", "app:1"])
    }

    @Test func aRateLimitHoldsForAsLongAsGitHubSays() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        bench.github.hooks[.queuedJobs(of: "o/app")] = { throw GitHubError.rateLimited(wait: .minutes(1)) }
        _ = await bench.scheduler.poll()
        bench.github.hooks[.queuedJobs(of: "o/app")] = nil
        bench.clock.advance(by: .seconds(59))
        _ = await bench.scheduler.poll()
        #expect(try bench.started() == [])
        bench.clock.advance(by: .seconds(1))
        _ = await bench.scheduler.poll()
        #expect(try bench.started() == ["app:1"])
    }

    @Test func aMissingPermissionHoldsUntilTheTokenHasIt() async throws {
        let bench = try Bench()
        _ = try bench.addRepo("app")
        _ = try bench.addRepo("ok")
        bench.queue(1, in: "o/app")
        let lack = Lack(permission: .administration, repo: "o/app")
        bench.github.change { $0.lacking = ["o/app": .administration] }
        bench.github.hooks[.jitConfig] = { throw GitHubError.lacks(lack) }
        await bench.poll(times: 2)
        #expect(try bench.store.token(bench.token).status == .rejected)
        #expect(await bench.checks.lack(of: bench.token) == lack)
        #expect(try bench.events(.token) == ["GitHub rejected the token for o/app"])

        bench.github.hooks[.jitConfig] = nil
        bench.queue(2, in: "o/ok")
        await bench.poll()
        #expect(try bench.started() == ["ok:2"], "the token still works there")

        bench.github.change { $0.lacking = [:] }
        await bench.checks.checkDue()
        await bench.poll()
        #expect(try bench.started() == ["ok:2", "app:1"])
    }

    @Test func aTokenThatMacOSKeepsTakesNoJobsAndIsNotRefused() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        bench.vault.change { $0.failure = .locked }
        await bench.poll(times: 3)
        #expect(try bench.started() == [] && bench.events(.token) == [])
        #expect(try bench.store.token(bench.token).status == .unchecked)
        #expect(await bench.scheduler.state.problems.isEmpty, "the alerts tell it")

        // The user unlocked the keychain.
        bench.vault.change { $0.failure = nil }
        await bench.poll(times: 3)
        #expect(try bench.started() == ["app:1"])
    }

    @Test func aJobThatEndedWhileTheTokenWasLockedStillGetsItsResult() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        await bench.poll()
        bench.github.finish(1, "success")
        bench.containers.end(bench.containers.now.vms[0].name)

        bench.vault.lockItems()
        let secrets = Secrets(store: bench.store, vault: bench.vault, clock: bench.clock)
        let restarted = Scheduler(
            store: bench.store, secrets: secrets, checks: bench.checks, github: bench.github, containers: bench.containers, clock: bench.clock)
        _ = await restarted.poll()
        #expect(try bench.store.openJobs().count == 1)
        try await secrets.unlock()
        _ = await restarted.poll()
        #expect(try bench.store.finishedJobs(limit: 9).map(\.result) == [.success])
    }

    @Test func theLoopPolls() async throws {
        let bench = try Bench(slots: 1)
        _ = try bench.addRepo()
        bench.queue(5)
        let loop = Task { await bench.scheduler.run() }
        try await eventually("the loop sleeps") { bench.clock.sleepers == 1 }
        #expect(try bench.started() == ["app:5"])
        loop.cancel()
        await loop.value
    }
}

@Suite struct ImageRequestTests {
    @Test(arguments: [
        (["self-hosted", "mac-mini"], ["mac-mini"], nil),
        (["mac-mini-node"], ["mac-mini-node"], "node"),
        (["mac-mini-node-24"], ["mac-mini-node-24"], "node-24"),
        (["mac-mini", "mac-mini-node"], ["mac-mini", "mac-mini-node"], "node"),
        (["Mac-Mini-Node"], ["Mac-Mini-Node"], "node"),
        (["ubuntu-latest"], nil, nil),
        (["mac-mini2"], nil, nil),
        (["mac-mini-"], nil, nil),
        ([], nil, nil),
    ] as [([String], [String]?, String?)])
    func theLabelsSayTheImage(_ labels: [String], _ wanted: [String]?, _ image: String?) {
        let request = ImageRequest(labels, repoLabel: "mac-mini")
        #expect(request?.labels == wanted && request?.imageName == image)
    }
}

@Suite struct SchedulerImageTests {
    @Test func jobsStartFromTheirImage() async throws {
        let bench = try Bench(slots: 4)
        let (node, python) = try (bench.addImage("node"), bench.addImage("python"))
        bench.build(node)
        bench.build(python)
        let site = try bench.addRepo("site") { $0.imageId = node.id }
        let jobs = [
            (id: Int64(1), label: "mac-mini", image: "node", tag: node.tag),
            (id: 2, label: "mac-mini-python", image: "python", tag: python.tag),
            (id: 3, label: "mac-mini-ubuntu", image: "ubuntu", tag: "gh-runner-image:1"),
        ]
        for job in jobs { bench.github.queue(job.id, in: "o/site", labels: [job.label]) }
        await bench.poll()
        let (specs, runners) = (bench.containers.now.started, bench.github.now.runners)
        try #require(specs.count == 3 && runners.count == 3)
        for (at, job) in jobs.enumerated() {
            #expect(specs[at].image == job.tag)
            #expect(try bench.job(job.id, of: site).image == job.image)
            // Only its own label, so that no other job can take the VM.
            #expect(runners[at].labels == ["self-hosted", "linux", "arm64", job.label])
        }
    }

    @Test func aJobForAnImageThatDoesNotExistWaits() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.github.queue(1, in: "o/app", labels: ["mac-mini-nodee"])
        await bench.poll()
        #expect(await bench.problems == [])
        await bench.poll()
        #expect(
            await bench.scheduler.state.problems
                == [Problem(.imageUnknown, .error, "A job of o/app asks for the image “nodee”, which does not exist.")])
        #expect(bench.github.now.runners == [])
        bench.build(try bench.addImage("nodee"))
        await bench.poll()
        #expect(await bench.problems == [])
        #expect(try bench.started() == ["app:1"])
    }

    @Test func aJobForAnImageThatIsNotBuiltWaitsAndHoldsUpNoOther() async throws {
        let bench = try Bench()
        let node = try bench.addImage("node")
        _ = try bench.addRepo()
        bench.github.queue(1, in: "o/app", labels: ["mac-mini-node"])
        bench.queue(2)
        await bench.poll(times: 2)
        #expect(await bench.problems == [.imageMissing])
        #expect(try bench.started() == ["app:2"])
        #expect(bench.github.now.runners.count == 1)
        await bench.scheduler.withoutStarts {
            await bench.poll()
            #expect(await bench.problems == [])
        }
        bench.build(node)
        await bench.poll()
        #expect(await bench.problems == [])
        #expect(try bench.started() == ["app:2", "app:1"])
    }

    @Test func aPollWithoutAJobDoesNotListTheImages() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.containers.hooks[.images] = { Issue.record("listed the images for nothing") }
        await bench.poll(times: 2)
    }
}

@Suite struct SchedulerProblemTests {
    @Test(arguments: [
        (ContainerError.failed("XPC connection error"), Problem.Kind.containerDown), (.notInstalled, .containerMissing),
        (.unreadable("container list"), .containerUnknown),
    ])
    func theContainerToolDoesNotWork(_ error: ContainerError, _ kind: Problem.Kind) async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.containers.hooks[.list] = { throw error }
        await bench.poll()
        #expect(await bench.problems == [])
        await bench.poll()
        #expect(await bench.problems == [kind])
        bench.containers.hooks[.list] = nil
        await bench.poll()
        #expect(await bench.problems == [])
    }

    @Test func aToolThatListsNoImagesIsAProblemToo() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        bench.containers.hooks[.images] = { throw ContainerError.failed("XPC connection error") }
        await bench.poll(times: 3)
        #expect(await bench.problems == [.containerDown])
        bench.containers.hooks[.images] = nil
        await bench.poll()
        #expect(await bench.problems == [])
    }

    /// After a restart of the Mac, Apple's service is off.
    @Test func theServiceIsStartedOnce() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        let reached = Gate(), release = Gate()
        bench.containers.hooks[.list] = { throw ContainerError.failed("Connection invalid") }
        bench.containers.hooks[.startService] = {
            reached.open()
            await release.wait()
        }
        let waking = Task { await bench.scheduler.wakeContainers() }
        await reached.wait()
        await bench.poll(times: 2)
        #expect(await bench.problems == [.other], "it says that the service starts")
        release.open()
        await waking.value
        await bench.poll()
        #expect(await bench.problems == [.containerDown])
        #expect(bench.containers.now.serviceStarts == 1)
    }

    @Test(arguments: [ContainerError.notInstalled, .unreadable("container list"), nil])
    func theServiceIsLeftAlone(_ error: ContainerError?) async throws {
        let bench = try Bench()
        bench.containers.hooks[.list] = { if let error { throw error } }
        await bench.scheduler.wakeContainers()
        #expect(bench.containers.now.serviceStarts == 0)
    }

    @Test(arguments: [GitHubError.unreachable("no such host"), .refused(status: 502, message: "")])
    func gitHubDownIsOneProblemForAllRepositories(_ error: GitHubError) async throws {
        let bench = try Bench()
        for name in ["a", "b"] {
            _ = try bench.addRepo(name)
            bench.github.hooks[.queuedJobs(of: "o/\(name)")] = { throw error }
        }
        await bench.poll()
        #expect(await bench.problems == [])
        await bench.poll()
        #expect(await bench.problems == [.githubDown])
        for name in ["a", "b"] { bench.github.hooks[.queuedJobs(of: "o/\(name)")] = nil }
        await bench.poll()
        #expect(await bench.problems == [])
    }

    @Test func withoutTheInternetNobodyBlamesGitHub() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.github.hooks[.queuedJobs(of: "o/app")] = { throw GitHubError.offline }
        await bench.poll(times: 2)
        #expect(await bench.problems == [.offline])
        bench.github.hooks[.queuedJobs(of: "o/app")] = nil
        await bench.poll()
        #expect(await bench.problems == [])
    }

    @Test func whenGitHubAsksToWaitTheUserReadsUntilWhen() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.github.hooks[.queuedJobs(of: "o/app")] = { throw GitHubError.rateLimited(wait: .minutes(30)) }
        await bench.poll(times: 3)
        let problem = try #require(await bench.scheduler.state.problems.first)
        #expect(problem.kind == .githubWait && problem.about == repo)
        #expect(problem.text.hasPrefix("GitHub asks this Mac to wait until ") && problem.text.hasSuffix(". New jobs of o/app start after that."))
        bench.github.hooks[.queuedJobs(of: "o/app")] = nil
        bench.clock.advance(by: .minutes(30))
        await bench.poll()
        #expect(await bench.problems == [])
    }

    @Test func gitHubDoesNotKnowARepository() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo("typo")
        bench.github.hooks[.queuedJobs(of: "o/typo")] = { throw GitHubError.refused(status: 404, message: "Not Found") }
        await bench.poll(times: 2)
        let text = "GitHub finds no repository o/typo. Check its name, and that its token can reach it."
        #expect(await bench.scheduler.state.problems == [Problem(.repoRefused, .error, text, about: repo)])
        try bench.change(repo) { $0.enabled = false }
        await bench.poll()
        #expect(await bench.problems == [])
    }

    @Test func aVMDoesNotStart() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1)
        bench.containers.hooks[.run] = { throw ContainerError.failed("no space left on device") }
        await bench.poll(times: 2)
        #expect(
            await bench.scheduler.state.problems
                == [Problem(.startFailed, .error, "A job of o/app does not start: Apple’s container tool says “no space left on device”.", about: repo)])
        bench.containers.hooks[.run] = nil
        bench.clock.advance(by: .minutes(1))
        await bench.poll()
        #expect(await bench.problems == [])
        #expect(try bench.started() == ["app:1"])
    }

    /// Each try leaves a runner on GitHub that nobody uses.
    @Test func startsThatFailAreRepeatedLessAndLess() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1...2)
        bench.containers.hooks[.run] = { throw ContainerError.failed("no space left on device") }
        var tries: [Int] = []
        for poll in 0..<60 {
            let before = bench.github.now.runners.count
            await bench.poll()
            if bench.github.now.runners.count > before { tries.append(poll) }
            // Once is no problem yet.
            #expect(await bench.problems == (poll == 0 ? [] : [.startFailed]))
        }
        // A poll takes 15 seconds, so these are 0, 1, 2, 4 and 5 minutes.
        #expect(tries == [0, 1, 5, 13, 29, 49])
        #expect(bench.github.now.runners.count == tries.count, "one try is enough to know")
    }

    @Test func aStartThatFailsHoldsUpNoOtherRepository() async throws {
        let bench = try Bench(slots: 3)
        _ = try bench.addRepo("a")
        _ = try bench.addRepo("b")
        for (id, repo) in [(1, "o/a"), (2, "o/b"), (3, "o/b")] as [(Int64, String)] { bench.queue(id, in: repo) }
        let tries = Mutex(0)
        bench.containers.hooks[.run] = {
            guard tries.withLock({ $0 += 1; return $0 }) > 1 else { throw ContainerError.failed("boom") }
        }
        await bench.poll()
        #expect(try bench.started() == ["b:2", "b:3"])
        bench.takeJobs()
        await bench.poll()
        #expect(try bench.started() == ["b:2", "b:3", "a:1"])
    }

    @Test func aStartThatFailsHoldsUpNoOtherImage() async throws {
        let bench = try Bench(slots: 3)
        _ = try bench.addRepo()
        let node = try bench.addImage("node")
        bench.build(node)
        bench.github.queue(1, in: "o/app", labels: ["self-hosted", "mac-mini-node"])
        bench.queue(2)
        bench.containers.hooks[.run] = {
            if bench.github.now.runners.last?.labels.contains("mac-mini-node") == true { throw ContainerError.failed("boom") }
        }
        await bench.poll(times: 3)
        #expect(try bench.started() == ["app:2"])
        #expect(await bench.problems == [.startFailed])
    }

    @Test func aChangeOfTheLimitsTriesAgainAtOnce() async throws {
        let bench = try Bench()
        _ = try bench.addRepo()
        bench.queue(1)
        bench.containers.hooks[.run] = { throw ContainerError.failed("not enough memory") }
        await bench.poll(times: 6)
        let tries = bench.github.now.runners.count
        await bench.poll()
        #expect(bench.github.now.runners.count == tries, "it waits now")
        bench.containers.hooks[.run] = nil
        try bench.setSlots(1)
        await bench.poll()
        #expect(try bench.started() == ["app:1"])
    }

    @Test(arguments: [false, true])
    func aRepositoryThatChangesDuringAPollGetsNoVM(isRemoved: Bool) async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1)
        bench.containers.hooks[.images] = {
            if isRemoved { try bench.store.deleteRepo(repo) } else { try bench.change(repo) { $0.enabled = false } }
        }
        await bench.poll()
        #expect(bench.github.now.runners.isEmpty && bench.vms.isEmpty)
    }
}

@Suite(.timeLimit(.minutes(1))) struct SchedulerCancelTests {
    @Test func cancelEndsTheVMAndTheRun() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(42, of: repo)
        let now = bench.clock.now
        #expect(try await bench.scheduler.cancel(job: job.id) == .told)
        #expect(bench.containers.now.killed == [job.vm] && bench.vms == [])
        #expect(bench.github.now.cancelledRuns == [420])
        #expect(await bench.scheduler.state.running == [])
        #expect(try bench.events(.vm) == ["CI of o/app started", "CI of o/app was stopped by hand"])
        for _ in 0..<2 {
            let row = try bench.job(42, of: repo)
            #expect(row.result == .stopped && row.finishedAt == now)
            await bench.poll()
        }
    }

    @Test func cancelEndsTheVMThatGitHubGaveTheJob() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        let (one, two) = (try bench.job(1, of: repo), try bench.job(2, of: repo))
        bench.github.report(JobReport(state: .running, steps: [], runner: two.vm), for: 1)
        bench.github.report(JobReport(state: .running, steps: [], runner: one.vm), for: 2)
        #expect(try await bench.scheduler.cancel(job: one.id) == .told)
        #expect(bench.containers.now.killed == [two.vm] && bench.github.now.cancelledRuns == [10])
        await bench.poll()
        #expect(try bench.job(1, of: repo).result == .stopped && bench.job(2, of: repo).finishedAt == nil)
        #expect(try bench.job(2, of: repo).vm == one.vm)
    }

    /// Its own VM is gone, because the job that ran there is over.
    @Test func cancelFindsTheOnlyVMThatIsLeft() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        let (one, two) = (try bench.job(1, of: repo), try bench.job(2, of: repo))
        bench.containers.end(one.vm)
        // A poll that GitHub does not answer sees only that the VM is gone.
        bench.github.hooks[.job] = { throw GitHubError.unreachable("connection reset") }
        await bench.poll()
        bench.github.hooks[.job] = nil
        bench.github.report(JobReport(state: .running, steps: [], runner: two.vm), for: 1)
        #expect(try await bench.scheduler.cancel(job: one.id) == .told)
        #expect(bench.containers.now.killed == [two.vm])
        #expect(try bench.job(1, of: repo).result == .stopped)
    }

    @Test func cancelOfAJobThatIsOverLeavesTheOtherOneAlone() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(1...2)
        await bench.poll()
        let (one, two) = (try bench.job(1, of: repo), try bench.job(2, of: repo))
        bench.containers.end(one.vm)
        bench.github.report(JobReport(state: .over("success", at: nil), steps: [], runner: one.vm), for: 2)
        #expect(try await bench.scheduler.cancel(job: two.id) == .told)
        #expect(try bench.job(2, of: repo).result == .success && bench.job(1, of: repo).finishedAt == nil)
        #expect(bench.vms.map(\.name) == [two.vm])
    }

    @Test(arguments: [
        (GitHubError.runIsOver, CancelAnswer.told), (.tokenRefused, .refused), (.unreachable("connection reset"), .silent),
    ])
    func theVMEndsWhateverGitHubSays(_ error: GitHubError, _ told: CancelAnswer) async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        bench.github.hooks[.cancelRun] = { throw error }
        #expect(try await bench.scheduler.cancel(job: job.id) == told)
        #expect(try bench.job(7, of: repo).result == .stopped && bench.vms == [])
        // This says nothing about reading jobs, so the token keeps its state.
        #expect(try bench.store.token(bench.token).status == .unchecked)
    }

    @Test func withoutATokenGitHubIsNotAsked() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        try bench.change(repo) { $0.tokenId = 0 }
        bench.github.hooks[.cancelRun] = { Issue.record("asked GitHub without a token") }
        #expect(try await bench.scheduler.cancel(job: job.id) == .silent)
        #expect(bench.vms == [])
    }

    @Test func onlyAJobThatRunsCanBeCancelled() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        await #expect(throws: StoreError.notFound) { try await bench.scheduler.cancel(job: job.id + 100) }
        try bench.store.finishJob(job.id, at: bench.clock.now, "success")
        await #expect(throws: SchedulerError.notRunning) { try await bench.scheduler.cancel(job: job.id) }
        #expect(bench.containers.now.killed == [])
    }

    @Test func aVMThatDoesNotEndKeepsItsJobOpen() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        bench.containers.hooks[.kill] = { throw ContainerError.failed("still listed after SIGKILL") }
        await #expect(throws: ContainerError.failed("still listed after SIGKILL")) { try await bench.scheduler.cancel(job: job.id) }
        #expect(try bench.job(7, of: repo).finishedAt == nil)
        #expect(try bench.events(.vmFailed) == ["could not end the VM \(job.vm) of job 7 of o/app"])
        // It can be tried again.
        bench.containers.hooks[.kill] = nil
        #expect(try await bench.scheduler.cancel(job: job.id) == .told)
    }

    @Test func aVMThatIsGoneAlreadyIsFine() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        bench.containers.end(job.vm)
        #expect(try await bench.scheduler.cancel(job: job.id) == .told)
        #expect(try bench.job(7, of: repo).result == .stopped)
    }

    /// GitHub still calls the job queued when it did not take the cancel.
    @Test func aCancelledJobGetsNoNewVMForAnHour() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        bench.queue(7)
        await bench.poll()
        bench.github.hooks[.cancelRun] = { throw GitHubError.tokenRefused }
        _ = try await bench.scheduler.cancel(job: try bench.job(7, of: repo).id)
        await bench.poll()
        #expect(try bench.started() == ["app:7"])
        bench.clock.advance(by: .hours(1))
        await bench.poll()
        #expect(try bench.started() == ["app:7", "app:7"])
    }

    /// The list hangs while a VM is frozen, and that is when people cancel.
    @Test func cancelDoesNotWaitForAPollThatHangs() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        let reached = Gate(), release = Gate()
        bench.containers.hooks[.list] = {
            reached.open()
            await release.wait()
        }
        let poll = Task { await bench.poll() }
        await reached.wait()
        #expect(try await bench.scheduler.cancel(job: job.id) == .told)
        release.open()
        await poll.value
        #expect(try bench.job(7, of: repo).result == .stopped)
    }

    @Test func aPollThatReadsTheResultMeanwhileDoesNotReplaceIt() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        bench.finish(bench.vms[0], "failure")
        let reached = Gate(), release = Gate()
        bench.github.hooks[.job] = {
            reached.open()
            await release.wait()
        }
        let poll = Task { await bench.poll() }
        await reached.wait()
        #expect(try await bench.scheduler.cancel(job: job.id) == .told)
        release.open()
        await poll.value
        #expect(try bench.job(7, of: repo).result == .stopped)
        #expect(try bench.events(.vm).count == 2)
    }

    @Test func aSecondCancelIsRefusedWhileOneRuns() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        let reached = Gate(), release = Gate()
        bench.containers.hooks[.kill] = {
            reached.open()
            await release.wait()
        }
        let first = Task { try await bench.scheduler.cancel(job: job.id) }
        await reached.wait()
        await #expect(throws: SchedulerError.notRunning) { try await bench.scheduler.cancel(job: job.id) }
        release.open()
        #expect(try await first.value == .told)
        #expect(bench.containers.now.killed == [job.vm])
    }

    @Test func theStepsComeFromGitHub() async throws {
        let bench = try Bench()
        let repo = try bench.addRepo()
        let job = try await bench.running(7, of: repo)
        let steps = [JobSteps.Step(number: 1, name: "Set up job", result: .success), .init(number: 2, name: "Typecheck", result: .running)]
        bench.github.report(JobReport(state: .running, steps: steps), for: 7)
        #expect(try await bench.scheduler.steps(ofJob: job.id) == steps)
        await #expect(throws: StoreError.notFound) { try await bench.scheduler.steps(ofJob: job.id + 100) }
        bench.github.hooks[.job] = { throw GitHubError.tokenRefused }
        await #expect(throws: GitHubError.tokenRefused) { try await bench.scheduler.steps(ofJob: job.id) }
        try bench.change(repo) { $0.tokenId = 0 }
        await #expect(throws: SchedulerError.noToken) { try await bench.scheduler.steps(ofJob: job.id) }
    }
}

@Suite(.timeLimit(.minutes(1))) struct SchedulerDrainTests {
    private func sleeps(_ bench: Bench) async throws { try await eventually("the drain sleeps") { bench.clock.sleepers == 1 } }

    /// Lets the drain look again until the clock is at `end`.
    private func advance(_ bench: Bench, to end: Date) async throws {
        while bench.clock.now < end {
            try await sleeps(bench)
            bench.clock.advance(by: min(.seconds(5), end.since(bench.clock.now)))
        }
    }

    @Test func eachVMGetsTheTimeOfItsRepository() async throws {
        let bench = try Bench(slots: 3)
        let short = try bench.addRepo("short") { $0.drainMinutes = 1 }
        let long = try bench.addRepo("long") { $0.drainMinutes = 2 }
        let quick = try bench.addRepo("quick") { $0.drainMinutes = 10 }
        for (id, name) in [(1, "short"), (2, "long"), (3, "quick")] as [(Int64, String)] { bench.queue(id, in: "o/\(name)") }
        await bench.poll()
        bench.takeJobs()
        let vms = Dictionary(uniqueKeysWithValues: bench.vms.map { ($0.job!.repoID, $0) })

        let start = bench.clock.now
        let drain = Task { await bench.scheduler.drain() }
        try await sleeps(bench)
        let state = await bench.scheduler.state
        #expect(state.draining && state.drainEndsAt == start + .minutes(10))
        bench.queue(4, in: "o/short")
        _ = await bench.scheduler.poll()
        #expect(try bench.started().count == 3)

        bench.finish(vms[quick]!)
        try await advance(bench, to: start + .seconds(10))
        try await eventually("the job that ended is closed") { try bench.job(3, of: quick).result == .success }
        #expect(await bench.scheduler.state.drainEndsAt == start + .minutes(2))

        try await advance(bench, to: start + .minutes(1))
        try await eventually("the first VM is stopped") { try bench.job(1, of: short).finishedAt != nil }
        let stopped = try bench.job(1, of: short)
        #expect(stopped.result == .stopped && stopped.finishedAt == start + .minutes(1))
        #expect(try bench.job(2, of: long).finishedAt == nil)

        try await advance(bench, to: start + .minutes(2))
        await drain.value
        #expect(try bench.job(2, of: long).result == .stopped)
        #expect(bench.containers.now.stopped == [vms[short]!.name, vms[long]!.name])
        #expect(try bench.events(.lifecycle) == ["drain started", "drain finished"])
    }

    @Test func withoutAVMItIsOverAtOnce() async throws {
        let bench = try Bench()
        await bench.scheduler.drain()
        #expect(try bench.events(.lifecycle) == ["drain started", "drain finished"])
    }

    @Test func withoutTheToolAndWithoutAJobItIsOverAtOnce() async throws {
        let bench = try Bench()
        bench.containers.hooks[.list] = { throw ContainerError.notInstalled }
        await bench.scheduler.drain()
        #expect(try bench.events(.lifecycle) == ["drain started", "drain finished"])
    }

    /// When the user logs out, macOS ends Apple's service too, and waits for the
    /// engine.
    @Test func aToolThatDoesNotAnswerHoldsNobodyUp() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo { $0.drainMinutes = 2 }
        bench.queue(1)
        await bench.poll()
        bench.containers.hooks[.list] = { throw ContainerError.failed("Connection invalid") }
        let start = bench.clock.now
        let drain = Task { await bench.scheduler.drain() }
        try await sleeps(bench)
        #expect(await bench.scheduler.state.drainEndsAt == start + .minutes(1))
        try await advance(bench, to: start + .minutes(1) - .seconds(1))
        try await sleeps(bench)
        #expect(try bench.events(.lifecycle) == ["drain started"])
        bench.clock.advance(by: .seconds(1))
        await drain.value
        #expect(try bench.events(.lifecycle) == ["drain started", "drain finished"])
        #expect(try bench.job(1, of: repo).finishedAt == nil)
    }

    @Test func aToolThatAnswersAgainGivesTheJobItsTime() async throws {
        let bench = try Bench(slots: 1)
        _ = try bench.addRepo { $0.drainMinutes = 2 }
        bench.queue(1)
        await bench.poll()
        bench.containers.hooks[.list] = { throw ContainerError.failed("Connection invalid") }
        let start = bench.clock.now
        let drain = Task { await bench.scheduler.drain() }
        try await advance(bench, to: start + .seconds(30))
        try await sleeps(bench)
        bench.containers.hooks[.list] = nil
        try await advance(bench, to: start + .seconds(90))
        try await sleeps(bench)
        #expect(await bench.scheduler.state.drainEndsAt == start + .minutes(2) && bench.vms.count == 1)
        drain.cancel()
        await drain.value
    }

    @Test func aVMWithoutAJobGetsTheStandardTime() async throws {
        let bench = try Bench(slots: 1)
        bench.containers.change { $0.vms.append(VM(name: "gha-123-4567", startedAt: t0)) }
        let drain = Task { await bench.scheduler.drain() }
        try await sleeps(bench)
        #expect(await bench.scheduler.state.drainEndsAt == t0 + .hours(1))
        bench.clock.advance(by: .minutes(60) - .seconds(1))
        try await sleeps(bench)
        #expect(bench.vms.count == 1)
        bench.clock.advance(by: .seconds(1))
        await drain.value
        #expect(bench.containers.now.stopped == ["gha-123-4567"])
    }

    @Test func aFrozenVMIsKilled() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo { $0.drainMinutes = 1 }
        let job = try await bench.running(1, of: repo)
        bench.containers.hooks[.stop] = { throw ContainerError.failed("container stop gave no answer in 30 seconds") }
        let drain = Task { await bench.scheduler.drain() }
        try await sleeps(bench)
        bench.clock.advance(by: .minutes(1))
        await drain.value
        #expect(bench.containers.now.killed == [job.vm] && bench.vms.isEmpty)
        #expect(try bench.job(1, of: repo).result == .stopped)
    }

    /// The engine ends then, and the next one finds the VM.
    @Test func aDrainThatIsCancelledWhileItStopsAVMKillsNothing() async throws {
        let bench = try Bench(slots: 1)
        let repo = try bench.addRepo { $0.drainMinutes = 1 }
        _ = try await bench.running(1, of: repo)
        let reached = Gate(), release = Gate()
        bench.containers.hooks[.stop] = {
            reached.open()
            await release.wait()
            throw ContainerError.failed("container stop: signal 15")
        }
        let drain = Task { await bench.scheduler.drain() }
        try await sleeps(bench)
        bench.clock.advance(by: .minutes(1))
        await reached.wait()
        drain.cancel()
        release.open()
        await drain.value
        #expect(bench.containers.now.killed.isEmpty && bench.vms.count == 1)
        #expect(try bench.job(1, of: repo).finishedAt == nil)
    }

    @Test func aCancelledDrainLeavesTheVMsAlone() async throws {
        let bench = try Bench(slots: 1)
        _ = try bench.addRepo()
        bench.queue(1)
        await bench.poll()
        let drain = Task { await bench.scheduler.drain() }
        try await sleeps(bench)
        drain.cancel()
        await drain.value
        #expect(bench.vms.count == 1)
        #expect(try bench.events(.lifecycle) == ["drain started"])
    }
}

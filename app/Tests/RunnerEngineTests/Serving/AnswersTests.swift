import Foundation
import RunnerWire
import Synchronization
import Testing
@testable import EngineFakes
@testable import RunnerEngine

/// The whole engine behind the answers, on fakes and a store in a folder of
/// its own.
final class ServingRig: Sendable {
    /// 00:30 on 14 November in the time zone of the tests, which is 2 hours
    /// ahead of UTC.
    static let start = Date(timeIntervalSince1970: 1_794_609_000)
    static let zone = TimeZone(secondsFromGMT: 2 * 3600)!

    let folder: URL
    let store: Store
    let vault = FakeVault()
    let clock = FakeClock(ServingRig.start)
    let github = FakeGitHub()
    let containers: FakeContainers
    let notifier = FakeNotifier()
    let secrets: Secrets
    let checks: TokenChecks
    let scheduler: Scheduler
    let images: ImageBuilder
    let alerts: AlertCenter
    let changes: Changes
    let door = FakeRemoteLogin()
    let book: GuestBook
    let answers: Answers
    let snapshots: SnapshotMaker
    private let jobNumber = Mutex<Int64>(1000)

    init() throws {
        // Short, because the path of a socket has little room.
        folder = URL(filePath: "/tmp/ghr-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try Store(path: folder.appending(path: "gh-runner.db").path)
        secrets = Secrets(store: store, vault: vault, clock: clock)
        checks = TokenChecks(store: store, secrets: secrets, github: github, clock: clock)
        containers = FakeContainers(clock: clock)
        scheduler = Scheduler(
            store: store, secrets: secrets, checks: checks, github: github, containers: containers, clock: clock,
            timeZone: Self.zone)
        images = ImageBuilder(store: store, scheduler: scheduler, github: github, containers: containers, clock: clock, folder: folder)
        let phones = PhoneBook(store: store, notifier: notifier, clock: clock, machine: "Runner Mac")
        alerts = AlertCenter(
            store: store, secrets: secrets, checks: checks, images: images, phones: phones, clock: clock, timeZone: Self.zone)
        changes = Changes(store: store, scheduler: scheduler, images: images, alerts: alerts, clock: clock)
        book = GuestBook(file: folder.appending(path: "ssh/authorized_keys"), paths: EnginePaths(data: folder))
        let machine = MachineInfo(name: "Runner Mac", cores: 8, memoryBytes: 16 << 30)
        answers = Answers(
            store: store, secrets: secrets, checks: checks, scheduler: scheduler, images: images, phones: phones, changes: changes,
            guests: Guests(book: book, door: door, name: "Runner Mac"), clock: clock,
            machine: machine, timeZone: Self.zone)
        snapshots = SnapshotMaker(
            store: store, scheduler: scheduler, images: images, alerts: alerts, clock: clock, version: "1.2.3",
            machine: machine, timeZone: Self.zone)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func ask<Answer>(_ call: EngineCall<Answer>) async throws -> Answer {
        try #require(try await answers.answer(call.request) as? Answer)
    }

    /// The sentence that refuses a request.
    func refusal(_ request: EngineRequest) async -> String? { await refused(request)?.sentence }

    func refused(_ request: EngineRequest) async -> Answers.Refusal? {
        do {
            _ = try await answers.answer(request)
            return nil
        } catch {
            return error as? Answers.Refusal
        }
    }

    var imageID: Int64 { get throws { try #require(try store.images().first).id } }

    @discardableResult
    func repo(_ name: String, token: Int64 = 0, label: String = "mac", enabled: Bool = true) throws -> Int64 {
        try store.addRepo(
            RepoSettings(owner: "o", name: name, label: label, tokenId: token, imageId: try imageID, enabled: enabled), at: clock.now)
    }

    func token(_ name: String, secret: String = "s3cret") throws -> Int64 {
        let id = try store.addToken(name: name, at: clock.now)
        try vault.keep(secret, for: id, in: store)
        return id
    }

    /// A job that started `ago` before now and ran for a minute. Without a
    /// result it still runs.
    @discardableResult
    func job(_ repo: Int64, ago: Duration = .zero, _ result: Conclusion? = nil, vm: String = "vm", runID: Int64 = 7) throws -> JobRow {
        let number = jobNumber.withLock { number in
            number += 1
            return number
        }
        let at = clock.now - ago
        let new = NewJob(githubID: number, repoID: repo, runID: runID, workflow: "CI", branch: "main", vm: vm, image: "ubuntu")
        let id = try store.startJob(new, at: at)
        if let result { try store.finishJob(id, at: at + .seconds(60), result) }
        return try store.job(id)
    }
}

private let secret = "github_pat_SECRET0123456789abcdef"

@Suite(.timeLimit(.minutes(1))) struct AnswersTests {
    let rig: ServingRig
    init() throws { rig = try ServingRig() }

    // MARK: Jobs

    @Test func theJobListPagesThroughJobsThatEndedAtOnce() async throws {
        let app = try rig.repo("app")
        var want: [Int64] = []
        for i in 0..<120 { want.append(try rig.job(app, ago: .seconds(100 - i / 40), "success").id) }
        var got: [Int64] = []
        var page = try await rig.ask(.jobs(JobQuery()))
        while true {
            #expect(page.jobs.count <= 50)
            got += page.jobs.map(\.id)
            guard page.more, let last = page.jobs.last else { break }
            page = try await rig.ask(.jobs(JobQuery(after: last.id)))
        }
        #expect(got == want.reversed())
    }

    @Test func aListOfExactlyOnePageHasNoMore() async throws {
        let app = try rig.repo("app")
        for _ in 0..<50 { try rig.job(app, ago: .seconds(60), "success") }
        let page = try await rig.ask(.jobs(JobQuery()))
        #expect(page.jobs.count == 50 && !page.more)
    }

    @Test func theJobListCanBeFiltered() async throws {
        let app = try rig.repo("a"), site = try rig.repo("b")
        let done = try rig.job(app, ago: .seconds(60), "success").id
        let running = try rig.job(app).id
        let other = try rig.job(site, ago: .seconds(61), "failure").id
        let ofSite = try await rig.ask(.jobs(JobQuery(repoId: site)))
        #expect(ofSite.jobs.map(\.id) == [other] && ofSite.jobs.first?.repo == "o/b")
        #expect(try await rig.ask(.jobs(JobQuery(result: .success))).jobs.map(\.id) == [done])
        #expect(try await rig.ask(.jobs(JobQuery(result: .running))).jobs.map(\.id) == [running])
        #expect(await rig.refusal(.jobs(JobQuery(after: 9999))) == "The job list has changed. Load it again.")
    }

    @Test func aJobShowsItsReadingsItsLinkAndAWarningWhileItIsNearItsLimit() async throws {
        let app = try rig.repo("app")
        let job = try rig.job(app, ago: .seconds(3000), vm: "long")
        var samples: [VMSample] = []
        for i in 0..<1000 {
            var used: Int64 = 100
            if i == 501 { used = 990 }
            if i == 999 { used = 960 }
            samples.append(VMSample(at: job.startedAt + .seconds(i * 3), vm: "long", memUsedBytes: used, memLimitBytes: 1000, cpuPercent: nil))
        }
        try rig.store.addSamples(host: nil, vms: samples)
        rig.clock.advance(by: .seconds(5))

        let detail = try await rig.ask(.job(job.id))
        #expect(detail.job.id == job.id && detail.job.repo == "o/app" && detail.vm == "long")
        #expect(detail.githubUrl?.absoluteString == "https://github.com/o/app/actions/runs/7/job/\(job.githubID)")
        #expect(detail.memLimitBytes == 1000 && detail.memPeakBytes == 990 && detail.memWarning)
        #expect(detail.points.count <= 300 && detail.points.contains { $0.memUsedBytes == 990 })

        rig.clock.advance(by: .minutes(5))
        #expect(try await !rig.ask(.job(job.id)).memWarning, "warning from an old reading")
    }

    @Test func aFinishedJobHasNoMemoryWarning() async throws {
        let job = try rig.job(try rig.repo("app"), ago: .seconds(30), "success", runID: 0)
        try rig.store.addSamples(host: nil, vms: [VMSample(at: rig.clock.now, vm: "vm", memUsedBytes: 99, memLimitBytes: 100, cpuPercent: 5)])
        let detail = try await rig.ask(.job(job.id))
        #expect(!detail.memWarning && detail.githubUrl == nil)
    }

    @Test func aJobThatIsGoneIsRefused() async throws {
        for request: EngineRequest in [.job(9999), .steps(job: 9999), .cancel(job: 9999)] {
            #expect(await rig.refusal(request) == "This job is no longer in the history.")
        }
    }

    @Test func theStepsOfAJobComeFromGitHubAndEveryFailureHasItsSentence() async throws {
        let job = try rig.job(try rig.repo("app", token: try rig.token("main")))
        let steps = [JobSteps.Step(number: 1, name: "Set up", result: .running, startedAt: rig.clock.now)]
        rig.github.report(JobReport(state: .running, steps: steps), for: job.githubID)
        #expect(try await rig.ask(.steps(job: job.id)).steps == steps)

        let failures: [(GitHubError, String, Remedy?)] = [
            (.tokenRefused, "GitHub refused the token, so the steps cannot be shown now.", .tokens),
            (.refused(status: 404, message: "Not Found"), "GitHub does not know this job.", nil),
            (.unreachable("boom internal"), "GitHub did not answer, so the steps cannot be shown now.", nil),
            (.offline, "This Mac has no connection to the internet, so the steps cannot be shown now.", nil),
            (.rateLimited(wait: .minutes(9)), "GitHub asks this Mac to wait, so the steps cannot be shown now.", nil),
        ]
        for (error, sentence, remedy) in failures {
            rig.github.hooks[.job] = { throw error }
            #expect(await rig.refused(.steps(job: job.id)) == .init(sentence, remedy))
        }
        let bare = try rig.job(try rig.repo("bare"))
        #expect(await rig.refusal(.steps(job: bare.id)) == "This repository has no token, so GitHub cannot be asked for the steps.")
    }

    @Test func aCancelSaysWhetherGitHubTookIt() async throws {
        let app = try rig.repo("app", token: try rig.token("main"))
        let told = try rig.job(app, vm: "gha-a"), refused = try rig.job(app, vm: "gha-b"), silent = try rig.job(app, vm: "gha-c")
        #expect(try await rig.ask(.cancel(job: told.id)) == Done(message: "Cancelled. The VM ended and GitHub was told."))
        rig.github.hooks[.cancelRun] = { throw GitHubError.tokenRefused }
        let lacking = "The job ended here, but the token may not cancel the run on GitHub. Give it “Actions: Read and write”."
        #expect(try await rig.ask(.cancel(job: refused.id)) == Done(message: lacking, remedy: .tokens))
        rig.github.hooks[.cancelRun] = { throw GitHubError.offline }
        let untold = "The job ended here, but GitHub did not hear of it, so the run may still show as running there. Cancel it on GitHub."
        #expect(try await rig.ask(.cancel(job: silent.id)) == Done(message: untold, remedy: .github(path: "o/app/actions/runs/\(silent.runID)")))
        #expect(try await rig.ask(.cancel(job: told.id)).message == "The job had already finished.")
    }

    @Test func aVMThatDoesNotEndIsSaid() async throws {
        let job = try rig.job(try rig.repo("app"), vm: "gha-a")
        rig.containers.hooks[.kill] = { throw ContainerError.failed("boom internal") }
        let sentence = "The VM of this job did not end, so the job may go on. Try again, or cancel the run on GitHub."
        #expect(await rig.refused(.cancel(job: job.id)) == .init(sentence, .github(path: "o/app/actions/runs/\(job.runID)")))
    }

    @Test func aCancelGoesOnWhenTheAppLeaves() async throws {
        let job = try rig.job(try rig.repo("app"), vm: "gha-a")
        let reached = Gate(), release = Gate()
        rig.containers.hooks[.kill] = {
            reached.open()
            await release.wait()
            try Task.checkCancellation()
        }
        let request = Task { try await rig.ask(.cancel(job: job.id)) }
        await reached.wait()
        request.cancel()
        release.open()
        _ = try await request.value
        #expect(try rig.store.job(job.id).result == .stopped)
    }

    // MARK: Events and series

    @Test func eventsComeInPagesAndByGroup() async throws {
        for i in 0..<60 { try rig.store.addEvent(.vm, "vm \(i)", at: rig.clock.now) }
        try rig.store.addEvent(.lifecycle, "started", at: rig.clock.now)
        let first = try await rig.ask(.events(EventQuery(group: .jobs)))
        #expect(first.events.count == 50 && first.more && first.events.first?.text == "vm 59")
        let rest = try await rig.ask(.events(EventQuery(group: .jobs, after: first.events.last?.id)))
        #expect(rest.events.count == 10 && !rest.more && rest.events.first?.text == "vm 9")
        #expect(try await rig.ask(.events(EventQuery(group: .runner))).events.map(\.kind) == [.lifecycle])
        #expect(await rig.refusal(.events(EventQuery(after: 9999))) == "The activity list has changed. Load it again.")
    }

    @Test func aSeriesSpansItsRangeAndSaysWhenAGapMeansThatTheRunnerWasOff() async throws {
        let at = rig.clock.now - .seconds(60)
        try rig.store.addSamples(
            host: HostSample(at: at, pressure: .normal, freePercent: 75, swapUsedBytes: 0, runningVMs: 1, cpuPercent: 40),
            vms: [VMSample(at: at, vm: "a", memUsedBytes: 5, memLimitBytes: 10, cpuPercent: 160)])
        let hour = try await rig.ask(.series(.hour))
        #expect(hour.to.timeIntervalSince(hour.from) == 3600 && hour.gapSeconds == 90)
        let point = try #require(hour.host.first)
        #expect(point.jobsCpuPercent == 20 && point.cpuPercent == 40 && point.memUsedPercent == 25 && point.running == 1)
        #expect(try await rig.ask(.series(.month)).gapSeconds == 3 * 30 * 24 * 3600 / 300)
    }

    // MARK: Settings

    @Test func runSettingsAreStoredAndNoted() async throws {
        #expect(await rig.refusal(.saveRunSettings(RunSettings(maxVms: 0))) == "The number of jobs at once must be from 1 to 64.")
        #expect(try rig.store.runSettings() == RunSettings())
        let done = try await rig.ask(.save(RunSettings(maxVms: 3, memory: " 8g ", cpus: 6, pollSeconds: 30)))
        #expect(done.message == "Saved. It counts for new jobs.")
        #expect(try await rig.ask(.runSettings) == RunSettings(maxVms: 3, memory: "8g", cpus: 6, pollSeconds: 30))
        let events = try rig.store.events(limit: 9)
        #expect(events.map(\.kind) == [.setup] && events.first?.text == "changed the run settings")
    }

    @Test func thePatternForTheJobsOfThisMacIsCheckedAndNoted() async throws {
        for (text, flaw) in [("e2e(", JobPattern.Flaw.notAnExpression), ("^(a+)+$", .tooSlow), ("e2e|", .matchesEverything), ("a\nb", .invisibleCharacter)] {
            #expect(await rig.refusal(.saveRunSettings(RunSettings(jobPattern: text))) == flaw.sentence)
        }
        #expect(try rig.store.runSettings() == RunSettings() && rig.store.events(limit: 9).isEmpty)
        _ = try await rig.ask(.save(RunSettings(jobPattern: " nightly|e2e\n")))
        #expect(try await rig.ask(.runSettings).jobPattern == "nightly|e2e")
        _ = try await rig.ask(.save(RunSettings(maxVms: 3, jobPattern: "nightly|e2e")))
        _ = try await rig.ask(.save(RunSettings(maxVms: 3, jobPattern: "nightly|e2e", leavesMatches: true)))
        _ = try await rig.ask(.save(RunSettings(maxVms: 3, leavesMatches: true)))
        #expect(try await rig.ask(.runSettings) == RunSettings(maxVms: 3))
        #expect(try rig.store.events(limit: 9).map(\.text).reversed() == [
            "changed the run settings", "this Mac takes only jobs that match “nightly|e2e”", "changed the run settings",
            "changed the run settings", "this Mac takes all jobs but those that match “nightly|e2e”", "changed the run settings", "this Mac takes all jobs",
        ])
    }

    @Test func aJobCannotGetMoreThanTheMacHas() async throws {
        #expect(await rig.refusal(.saveRunSettings(RunSettings(cpus: 9))) == "This Mac has 8 CPU cores, so a job cannot get 9.")
        #expect(
            await rig.refusal(.saveRunSettings(RunSettings(memory: "17g"))) == "This Mac has 16384 MB of RAM, so a job cannot get 17408 MB.")
        #expect(await rig.refusal(.saveRunSettings(RunSettings(memory: "511m"))) == "A job needs at least 512 MB of RAM.")
        #expect(await rig.refusal(.saveRunSettings(RunSettings(memory: "0m"))) == "A job needs at least 512 MB of RAM.")
        #expect(await rig.refusal(.saveRunSettings(RunSettings(memory: "9000000000000000000g"))) == "The RAM must look like 3g or 3584m.")
        #expect(try await rig.ask(.save(RunSettings(maxVms: 24, memory: "533m", cpus: 8))).message == "Saved. It counts for new jobs.")
    }

    @Test func aPauseHoldsTheJobsUntilSomeoneResumes() async throws {
        let end = ServingRig.start + .hours(1)
        #expect(await rig.refusal(.pause(until: ServingRig.start, everything: false)) == "This time is over. Choose a later one.")
        #expect(try await rig.snapshots.snapshot().pause == nil)
        #expect(try await rig.ask(.pause(until: end, everything: false)).message == "Paused. Running jobs go on.")
        #expect(try await rig.snapshots.snapshot().pause == Pause(cause: .button, until: end))
        #expect(try await rig.ask(.resume).message == "New jobs start again.")
        #expect(try await rig.snapshots.snapshot().pause == nil)
        let events = try rig.store.events(limit: 9)
        #expect(events.map(\.text) == ["new jobs start again", "new jobs wait until \(end.time(in: ServingRig.zone))"] && events.allSatisfy { $0.kind == .setup })
    }

    @Test func thePauseRuleIsCheckedAndStored() async throws {
        #expect(try await rig.ask(.pauseRule) == PauseRule())
        #expect(await rig.refusal(.savePauseRule(PauseRule(pattern: "e2e("))) == JobPattern.Flaw.notAnExpression.sentence)
        let always = PauseHours(days: Set(Weekday.allCases), start: 60, end: 60)
        #expect(
            await rig.refusal(.savePauseRule(PauseRule(usesHours: true, hours: always)))
                == "These hours never end. Leave some time for the jobs, or pause without an end.")
        #expect(try await rig.ask(.pauseRule) == PauseRule())
        // The clock of the rig stands at 00:30.
        let nights = PauseHours(days: Set(Weekday.allCases), start: 22 * 60, end: 6 * 60)
        #expect(try await rig.ask(.save(PauseRule(usesHours: true, hours: nights, pattern: " nightly|e2e "))).message == "Saved.")
        #expect(try await rig.ask(.pauseRule) == PauseRule(usesHours: true, hours: nights, pattern: "nightly|e2e"))
        let now = try await rig.snapshots.snapshot()
        #expect(now.pause == Pause(cause: .hours, until: ServingRig.start + .minutes(330), only: "nightly|e2e") && now.pausePattern == "nightly|e2e")
    }

    @Test func anotherMacCannotPause() {
        let requests: [EngineRequest] = [.pause(until: nil, everything: true), .resume, .pauseRule, .savePauseRule(PauseRule())]
        for request in requests { #expect(!request.isForWatchers) }
    }

    @Test func alertSettingsAreStored() async throws {
        #expect(try await rig.ask(.alertSettings) == AlertSettings())
        #expect(try await rig.ask(.save(AlertSettings(setupProblems: false, pressure: true))).message == "Saved.")
        #expect(try await rig.ask(.alertSettings) == AlertSettings(setupProblems: false, pressure: true))
    }

    @Test func aPhoneIsAddedTestedAndRemoved() async throws {
        #expect(try await rig.ask(.phones).phones.isEmpty)
        #expect(try await rig.ask(.addPhone(FakePhone("iPhone").pass)).message == "iPhone is connected.")
        let phone = try #require(try await rig.ask(.phones).phones.first)
        #expect(phone.name == "iPhone")
        #expect(try await rig.ask(.testPhone(phone.id)).message == "Sent. Look at your iPhone.")
        rig.notifier.hooks["iPhone"] = { throw PushError.unreachable("Apple’s push service cannot be reached") }
        #expect(await rig.refusal(.testPhone(phone.id)) == "The test message did not get through: Apple’s push service cannot be reached.")
        #expect(try await rig.ask(.removePhone(phone.id)).message == "iPhone gets no more messages.")
        #expect(try await rig.ask(.phones).phones.isEmpty)
        #expect(try await rig.ask(.removePhone(phone.id)).message == "It gets no more messages.")
        #expect(try rig.store.events(limit: 9).map(\.text) == ["removed iPhone, which gets no more messages", "connected iPhone for messages"])
        #expect([EngineRequest.phones, .addPhone(FakePhone().pass), .testPhone(1), .removePhone(1)].allSatisfy { !$0.isForWatchers })
    }

    // MARK: Repositories

    @Test func repositoriesAreAddedChangedAndRemoved() async throws {
        var settings = RepoSettings(owner: " o ", name: "one", label: "mac", imageId: try rig.imageID, drainMinutes: 90)
        #expect(try await rig.ask(.addRepo(settings)).message == "Added o/one.")
        #expect(await rig.refusal(.addRepo(settings)) == "o/one is in the list already.")
        settings.name = "two"
        _ = try await rig.ask(.addRepo(settings))
        let repos = try await rig.ask(.repos).repos
        #expect(repos.map(\.settings.name) == ["one", "two"] && repos.first?.settings.drainMinutes == 90)
        let two = try #require(repos.last).id

        settings.name = "one"
        #expect(await rig.refusal(.updateRepo(two, settings)) == "Another repository has this owner and name.")
        #expect(await rig.refusal(.updateRepo(999, settings)) == "This repository does not exist any more.")
        settings.imageId = 99
        #expect(await rig.refusal(.updateRepo(two, settings)) == "Pick an image from the list.")
        (settings.name, settings.imageId) = ("three", try rig.imageID)
        #expect(try await rig.ask(.updateRepo(two, settings)).message == "Saved o/three.")
        #expect(try await rig.ask(.deleteRepo(two)).message == "Removed the repository and its job history.")
        #expect(await rig.refusal(.deleteRepo(two)) == "This repository does not exist any more.")
        #expect(try rig.store.events(limit: 9).map(\.text) == ["added repository o/two", "added repository o/one"])
    }

    // MARK: Tokens

    /// Fails when an answer, an event or the database holds the secret.
    private func expectNoSecret(in text: [String]) throws {
        for text in text + (try rig.store.events(limit: 99).map(\.text)) { #expect(!text.contains("SECRET")) }
        for file in try FileManager.default.contentsOfDirectory(atPath: rig.folder.path) where file.hasPrefix("gh-runner.db") {
            let bytes = try Data(contentsOf: rig.folder.appending(path: file))
            #expect(bytes.range(of: Data("SECRET".utf8)) == nil, "\(file)")
        }
    }

    @Test func aSecretStaysInTheVault() async throws {
        rig.github.hooks[.expiry] = { throw GitHubError.tokenRefused }
        let mistyped = try await rig.ask(.addToken(TokenDraft(name: "typo", secret: "\(secret)typo")))
        #expect(!mistyped.accepted && mistyped.message == "GitHub refused the token. Copy it again, or make a new one.")
        _ = try await rig.ask(.deleteToken(mistyped.id))
        rig.github.hooks[.expiry] = nil

        let added = try await rig.ask(.addToken(TokenDraft(name: " main ", secret: " \(secret)\n")))
        #expect(added.accepted && added.message == "GitHub accepted the token. It has no expiry date.")
        #expect(rig.vault.secrets == [secret])
        try rig.repo("app", token: added.id)

        let expiry = Date(timeIntervalSince1970: 1_798_668_000)
        rig.github.change { $0.expiry = expiry }
        let replaced = try await rig.ask(.replaceToken(added.id, secret: secret + "new"))
        #expect(replaced.message == "GitHub accepted the token. It expires on \(expiry.day(in: ServingRig.zone, withYear: true)).")
        #expect(rig.vault.secrets == [secret + "new"])
        rig.github.change { $0.expiry = nil }
        #expect(try await rig.ask(.checkToken(added.id)).message == "GitHub accepted the token. It has no expiry date.")

        rig.github.hooks[.access(to: "o/app")] = { throw GitHubError.tokenRefused }
        let refused = try await rig.ask(.checkToken(added.id))
        #expect(!refused.accepted && refused.message == "GitHub refused the token. Check that it is valid and can reach the repository.")
        rig.github.hooks[.access(to: "o/app")] = { throw GitHubError.noRepo("o/app") }
        let hidden = try await rig.ask(.checkToken(added.id))
        #expect(!hidden.accepted && hidden.message == "GitHub finds no repository o/app. Check its name, and that its token can reach it.")
        rig.github.hooks[.access(to: "o/app")] = { throw GitHubError.unreachable("Bearer \(secret)new failed") }
        let failed = try await rig.ask(.checkToken(added.id))
        #expect(!failed.accepted && failed.message == "GitHub did not answer, so nobody checked the token yet. It is saved.")

        let listed = try await rig.ask(.tokens).tokens
        #expect(listed.map(\.name) == ["main"] && listed.first?.usedBy == ["o/app"] && listed.first?.lastStatus == .error)
        let twice = await rig.refusal(.addToken(TokenDraft(name: "main", secret: secret)))
        #expect(twice == "A token with this name exists. Pick another name, or replace that token.")
        try expectNoSecret(in: [added.message, replaced.message, refused.message, failed.message, try #require(twice)])
    }

    @Test func aSecretHasToBeOneWord() async throws {
        for pasted in ["", "  ", "\(secret) two", "a\tb", "a\nb"] {
            let sentence = await rig.refusal(.addToken(TokenDraft(name: "a", secret: pasted)))
            #expect(sentence == "Paste the token as one word, with no spaces.")
            #expect(await rig.refusal(.replaceToken(9, secret: pasted)) == sentence)
        }
        #expect(await rig.refusal(.addToken(TokenDraft(name: "", secret: secret))) == "Give the token a name of 1 to 64 characters.")
        #expect(await rig.refusal(.replaceToken(9, secret: secret)) == "This token does not exist any more.")
        #expect(try rig.store.tokens().isEmpty)
        try expectNoSecret(in: [])
    }

    @Test func aTokenThatCannotBeSavedLeavesNoRow() async throws {
        for (failure, refusal): (VaultError, Answers.Refusal) in [
            (.failed("no"), .init("The token could not be saved. The log says why.", .log)),
            (.locked, .init("The keychain of this Mac is locked, so the token cannot be saved. Unlock it and try again.")),
        ] {
            rig.vault.change { $0.failure = failure }
            #expect(await rig.refused(.addToken(TokenDraft(name: "a", secret: secret))) == refusal)
            #expect(try rig.store.tokens().isEmpty)
        }
    }

    @Test func aCheckSaysWhichPermissionIsMissing() async throws {
        let id = try rig.token("main")
        for name in ["one", "two"] { try rig.repo(name, token: id) }
        for (permission, message): (Lack.Permission, String) in [
            (.administration, "The token may not register runners in o/two. Give it “Administration: Read and write” on GitHub."),
            (.actions, "The token may not see the jobs of o/two. Give it “Actions: Read and write” on GitHub."),
        ] {
            rig.github.change { $0.lacking = ["o/two": permission] }
            let check = try await rig.ask(.checkToken(id))
            #expect(!check.accepted && check.message == message)
        }
        #expect(try rig.store.token(id).status == .rejected)
    }

    @Test func theRepositoriesOfATokenAreListed() async throws {
        let id = try rig.token("main")
        let repos = [ReachableRepos.Repo(name: "o/shop", isPrivate: true), ReachableRepos.Repo(name: "o/site", isPrivate: false)]
        rig.github.change { $0.reachable = repos }
        #expect(try await rig.ask(.reachableRepos(of: id)).repos == repos)

        for (error, refusal): (GitHubError, Answers.Refusal) in [
            (.tokenRefused, .init("GitHub refused the token, so the repositories cannot be listed now.", .tokens)),
            (.unreachable("no network"), .init("GitHub did not answer, so the repositories cannot be listed now.")),
        ] {
            rig.github.hooks[.reachableRepos] = { throw error }
            #expect(await rig.refused(.reachableRepos(id)) == refusal)
        }
        #expect(await rig.refusal(.reachableRepos(99)) == "This token does not exist any more.")
        let locked = try rig.token("locked")
        rig.vault.lockItems()
        #expect(await rig.refusal(.reachableRepos(locked)) == "macOS keeps the token from the runner. Allow it first.")
        #expect(await rig.refusal(.checkToken(locked)) == "macOS keeps the token from the runner. Allow it first.")
    }

    @Test func aRepositoryIsCheckedRightAfterItWasSaved() async throws {
        let id = try rig.token("main")
        rig.github.change { $0.publicRepos = ["o/one"] }
        let image = try rig.imageID
        func settings(_ name: String) -> RepoSettings { RepoSettings(owner: "o", name: name, label: "mac", tokenId: id, imageId: image) }
        _ = try await rig.ask(.addRepo(settings("one")))
        try await eventually { try await rig.snapshots.snapshot().problems.map(\.kind) == [.repoPublic] }

        rig.github.change { $0.lacking = ["o/two": .administration] }
        _ = try await rig.ask(.updateRepo(1, settings("two")))
        try await eventually { try await rig.snapshots.snapshot().problems.map(\.kind) == [.tokenRejected] }
    }

    @Test func theUserDecidesAboutPullRequestsFromOutside() async throws {
        let id = try rig.token("main")
        for name in ["one", "two"] { try rig.repo(name, token: id) }
        rig.github.change { $0.publicRepos = ["o/one", "o/two"] }
        _ = try await rig.ask(.checkToken(id))
        let repos = try await rig.ask(.repos).repos
        #expect(repos.map(\.audience) == [.anyone, .anyone])
        #expect(try await rig.snapshots.snapshot().problems.map(\.about) == repos.map(\.id))

        rig.github.hooks[.requireApproval] = { throw GitHubError.tokenRefused }
        let sentence = "The token may not change this setting. Turn on “Require approval for all external contributors” on GitHub."
        #expect(await rig.refused(.requireApproval(repos[0].id)) == .init(sentence, .github(path: "o/one/settings/actions")))
        rig.github.hooks[.requireApproval] = { throw GitHubError.offline }
        #expect(await rig.refusal(.requireApproval(repos[0].id)) == "This Mac has no connection to the internet, so nothing was changed.")
        rig.github.hooks[.requireApproval] = nil
        _ = try await rig.ask(.requireApproval(in: repos[0].id))
        #expect(rig.github.now.approvedRepos == ["o/one"])
        _ = try await rig.ask(.acceptPublic(repos[1].id))
        #expect(try await rig.snapshots.snapshot().problems.isEmpty)
        #expect(try await rig.ask(.repos).repos.map(\.audience) == [.approved, .anyone], "the user still sees what holds")
        for request in [EngineRequest.requireApproval(99), .acceptPublic(99)] { #expect(await rig.refusal(request) == "This repository does not exist any more.") }
    }

    @Test func theUserLetsTheRunnerReadItsTokensAgain() async throws {
        let id = try rig.token("main")
        try rig.repo("app", token: id)
        rig.vault.lockItems()
        #expect(try await rig.snapshots.snapshot().problems.map(\.kind) == [.tokenLocked])

        rig.vault.hooks[.ask] = { throw VaultError.locked }
        #expect(await rig.refusal(.unlockTokens) == "macOS still keeps the tokens from the runner. Jobs wait until you allow it.")
        rig.vault.hooks[.ask] = nil
        #expect(try await rig.ask(.unlockTokens).message == "The runner can read its tokens again.")
        #expect(try await rig.snapshots.snapshot().problems.isEmpty)
        try await eventually("the token is checked at once") { try rig.store.token(id).status == .ok }
    }

    @Test func theQuestionOfMacOSHoldsNobodyUp() async throws {
        let id = try rig.token("main")
        try rig.repo("app", token: id)
        rig.vault.lockItems()
        let (asked, answer) = (Gate(), Gate())
        rig.vault.hooks[.ask] = {
            asked.open()
            await answer.wait()
        }
        let unlock = Task { try await rig.ask(.unlockTokens) }
        await asked.wait()
        #expect(await rig.refusal(.unlockTokens) == "macOS is asking you already. Look for its window.")
        #expect(await rig.refusal(.replaceToken(id, secret: secret)) == "macOS is asking you about the tokens. Answer its window first.")
        #expect(await rig.refusal(.addToken(TokenDraft(name: "a", secret: secret))) != nil)
        #expect(try await rig.snapshots.snapshot().problems.map(\.kind) == [.tokenLocked])

        unlock.cancel()
        await #expect(throws: CancellationError.self) { try await unlock.value }
        answer.open()
        try await eventually("the answer counts all the same") { await rig.secrets.trouble(of: id) == nil }
    }

    @Test func aTokenInUseStays() async throws {
        let gone = try rig.store.addToken(name: "gone", at: rig.clock.now)
        #expect(await rig.refusal(.checkToken(gone)) == "The token is not in the keychain any more. Paste it again.")
        let id = try rig.token("main")
        let app = try rig.repo("app", token: id)
        #expect(await rig.refusal(.deleteToken(id)) == "This token is in use by o/app. Pick another token there first.")
        #expect(rig.vault.secrets == ["s3cret"])
        _ = try await rig.ask(.deleteRepo(app))
        #expect(try await rig.ask(.deleteToken(id)).message == "Deleted the token main.")
        #expect(rig.vault.secrets.isEmpty)
        #expect(await rig.refusal(.deleteToken(id)) == "This token does not exist any more.")
        #expect(await rig.refusal(.checkToken(id)) == "This token does not exist any more.")
    }

    // MARK: Images

    @Test func imagesAreAddedAndChanged() async throws {
        let first = try rig.imageID
        #expect(await rig.refusal(.addImage(ImageRecipe(name: "two words", baseImage: "a"))) != nil)
        let added = try await rig.ask(.addImage(ImageRecipe(name: " Node ", baseImage: " node:24 ", runnerVersion: " v2.1.3 ")))
        #expect(try rig.store.image(added.id).recipe == ImageRecipe(name: "node", baseImage: "node:24", runnerVersion: "2.1.3"))
        let same = "Another image has this name."
        #expect(await rig.refusal(.addImage(ImageRecipe(name: "node", baseImage: "a"))) == same)
        #expect(await rig.refusal(.updateImage(first, ImageRecipe(name: "node", baseImage: "a"))) == same)
        #expect(await rig.refusal(.updateImage(99, ImageRecipe(name: "x", baseImage: "a"))) == "This image does not exist any more.")
        _ = try await rig.ask(.updateImage(added.id, ImageRecipe(name: "node22", baseImage: "node:22")))
        #expect(try rig.store.events(limit: 9).map(\.text) == ["changed the image node22", "added the image node"])
    }

    @Test func theImageListSaysWhoUsesEachImage() async throws {
        let node = try rig.store.addImage(ImageRecipe(name: "node", baseImage: "node:24"), at: rig.clock.now)
        try rig.repo("site")
        let build = try rig.store.startBuild(of: try rig.store.image(node), at: rig.clock.now)
        let list = try await rig.ask(.images)
        #expect(list.images.map(\.usedBy) == [["o/site"], []])
        #expect(list.builds.map(\.id) == [build] && list.builds.first?.status == .running)
    }

    @Test func withoutTheToolTheImagesAreStillThere() async throws {
        rig.containers.hooks[.images] = { throw ContainerError.failed("the service is not running") }
        let release = Gate()
        rig.containers.hooks[.build] = { await release.wait() }
        let build = try await rig.ask(.build(image: try rig.imageID)).id
        let list = try await rig.ask(.images)
        #expect(!list.isCertain && list.images.map(\.building) == [true] && list.builds.map(\.id) == [build])
        #expect(try await rig.ask(.stopBuild).message == "Stopped the build. Jobs start again.")
        release.open()
        rig.containers.hooks[.images] = nil
        rig.clock.advance(by: .seconds(15))
        let after = try await rig.ask(.images)
        #expect(after.isCertain && after.images.map(\.building) == [false] && after.builds.first?.status == .stopped)
    }

    @Test func anImageThatIsNeededStays() async throws {
        let first = try rig.imageID
        #expect(await rig.refusal(.deleteImage(first)) == "The runner needs one image. Change this one, or add another first.")
        try rig.repo("app")
        #expect(await rig.refusal(.deleteImage(first)) == "This image is in use by o/app. Pick another image there first.")
        #expect(await rig.refusal(.deleteImage(99)) == "This image does not exist any more.")
    }

    @Test func anImageIsBuiltAndDeleted() async throws {
        let node = try await rig.ask(.addImage(ImageRecipe(name: "node", baseImage: "node:24", runnerVersion: "2.1.3"))).id
        #expect(await rig.refusal(.build(image: 99)) == "This image does not exist any more.")
        #expect(await rig.refusal(.buildLog(99)) == "This build has no log.")
        let release = Gate()
        rig.containers.change { $0.buildOutput = String(repeating: "ä", count: 40 << 10) + "END" }
        rig.containers.hooks[.build] = { await release.wait() }
        let build = try await rig.ask(.build(image: node)).id
        #expect(await rig.refusal(.build(image: node)) == "A build runs already. Wait until it ends.")
        #expect(await rig.refusal(.deleteImage(node)) == "This image is being built. Wait until the build ends.")
        release.open()
        try await eventually { try await rig.ask(.buildLog(build)).done }
        let log = try await rig.ask(.buildLog(build))
        #expect(log.truncated && log.text.utf8.count <= 64 << 10 && log.text.contains("END") && !log.text.contains("\u{FFFD}"))
        try await eventually { try await rig.ask(.images).images.allSatisfy { !$0.building } }
        #expect(try await rig.ask(.deleteImage(node)).message == "Deleted the image node.")
        #expect(try rig.store.images().count == 1)
    }
}

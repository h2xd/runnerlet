import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

/// Alerts on a fresh database whose one image, "ubuntu", is built. The events
/// from before are behind it.
private struct Bench {
    let store: Store
    let vault = FakeVault()
    let clock = FakeClock()
    let github = FakeGitHub()
    let notifier = FakeNotifier()
    let secrets: Secrets
    let checks: TokenChecks
    let containers: FakeContainers
    let images: ImageBuilder
    let alerts: AlertCenter

    init() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ghr-alerts-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try Store(path: folder.appending(path: "db").path)
        containers = FakeContainers(clock: clock, images: ["gh-runner-image:1"])
        secrets = Secrets(store: store, vault: vault, clock: clock)
        checks = TokenChecks(store: store, secrets: secrets, github: github, clock: clock)
        let scheduler = Scheduler(store: store, secrets: secrets, checks: checks, github: github, containers: containers, clock: clock)
        images = ImageBuilder(store: store, scheduler: scheduler, github: github, containers: containers, clock: clock, folder: folder)
        alerts = AlertCenter(
            store: store, secrets: secrets, checks: checks, images: images,
            phones: PhoneBook(store: store, notifier: notifier, clock: clock, machine: "Mac mini"), clock: clock, timeZone: .gmt)
        try store.addPhone(FakePhone("iPhone").pass, at: clock.now)
        try await alerts.pollEvents()
    }

    /// The alerts after a restart: the same database, and no check yet.
    func restarted(with secrets: Secrets? = nil) -> AlertCenter {
        let secrets = secrets ?? self.secrets
        return AlertCenter(
            store: store, secrets: secrets, checks: TokenChecks(store: store, secrets: secrets, github: github, clock: clock), images: images,
            phones: PhoneBook(store: store, notifier: notifier, clock: clock, machine: "Mac mini"), clock: clock, timeZone: .gmt)
    }

    /// A token that works, and a repository that uses it.
    @discardableResult
    func token(_ name: String = "main", enabled: Bool = true, savedAgo age: Duration = .zero) throws -> Int64 {
        let id = try store.addToken(name: name, at: clock.now - age)
        try vault.keep("ghp", for: id, in: store)
        try store.noteCheck(ofToken: id, at: clock.now, .ok)
        try store.addRepo("o/\(name)", tokenID: id, enabled: enabled)
        return id
    }

    var titles: [String] { notifier.sent.map(\.title) }

    func settings(_ edit: (inout AlertSettings) -> Void) throws {
        var settings = try store.alertSettings()
        edit(&settings)
        try store.save(settings)
    }

    func event(_ kind: EventKind, _ text: String = "it happened") throws { try store.addEvent(kind, text, at: clock.now) }

    func active(_ key: String) throws -> Bool { try store.alertState(key).active }

    /// Moves on and saves one reading of a VM with a busy CPU.
    func reading(after step: Duration = .seconds(30), _ vm: String = "gha-1-7", usedMiB: Int64 = 1018, cpu: Double? = 200) throws {
        clock.advance(by: step)
        let sample = VMSample(at: clock.now, vm: vm, memUsedBytes: usedMiB << 20, memLimitBytes: 1024 << 20, cpuPercent: cpu)
        try store.addSamples(host: nil, vms: [sample])
    }

    func hostReading(after step: Duration, _ pressure: Pressure) throws {
        clock.advance(by: step)
        let sample = HostSample(at: clock.now, pressure: pressure, freePercent: 5, swapUsedBytes: 0, runningVMs: 1, cpuPercent: nil)
        try store.addSamples(host: sample, vms: [])
    }
}

struct AlertCenterTests {
    @Test func someEventsBecomeMessagesWhenTheirKindIsOn() async throws {
        let bench = try await Bench()
        try bench.settings { $0.lifecycle = true }
        let kinds: [EventKind] = [.lifecycle, .imageUpdated, .vmFailed, .buildFailed, .vm, .setup]
        for kind in kinds { try bench.event(kind, "\(kind.rawValue) happened") }
        try await bench.alerts.pollEvents()
        #expect(bench.titles == ["Lifecycle happened", "Runner image updated", "A VM failed"])
        #expect(bench.notifier.sent.map(\.priority) == [.low, .normal, .high])

        try bench.settings { ($0.lifecycle, $0.imageUpdated, $0.vmTrouble) = (false, false, false) }
        bench.clock.advance(by: .days(1))
        for kind in kinds { try bench.event(kind) }
        try await bench.alerts.pollEvents()
        #expect(bench.titles.count == 3)
    }

    @Test func aFailingVMIsToldOnceADay() async throws {
        let bench = try await Bench()
        for _ in 0..<3 {
            try bench.event(.vmFailed)
            try await bench.alerts.pollEvents()
        }
        #expect(bench.titles.count == 1)
        #expect(try bench.active("event:vm-failed"))
        bench.clock.advance(by: .days(1))
        try bench.event(.vmFailed)
        try await bench.alerts.pollEvents()
        #expect(bench.titles.count == 2)
    }

    @Test func oldEventsSendNothing() async throws {
        let bench = try await Bench()
        try bench.settings { $0.lifecycle = true }
        try bench.event(.lifecycle, "stopped long ago")
        bench.clock.advance(by: .hours(2))
        try await bench.alerts.pollEvents()
        #expect(bench.titles.isEmpty)
        #expect(try bench.store.lastAlertedEvent() == bench.store.newestEventID())
    }

    @Test func theRunLoopPollsAndSendsWhatStillWaitsAtTheEnd() async throws {
        let bench = try await Bench()
        try bench.settings { $0.lifecycle = true }
        let run = Task { await bench.alerts.run() }
        try await waitUntil { bench.clock.sleepers == 1 }
        try bench.event(.lifecycle, "drain started")
        bench.clock.advance(by: .seconds(15))
        try await waitUntil { bench.titles.count == 1 && bench.clock.sleepers == 1 }

        try bench.event(.lifecycle, "drain finished")
        run.cancel()
        await run.value
        #expect(bench.titles == ["The runner stops when its jobs are done", "The last job is done, so the runner stops"])
    }

    @Test func aTokenProblemIsSentOnceADayAndForgottenWhenItEnds() async throws {
        let bench = try await Bench()
        let id = try bench.token()
        try bench.store.noteCheck(ofToken: id, at: bench.clock.now, .ok, expiresAt: bench.clock.now + .days(3))

        try await bench.alerts.checkRules()
        bench.clock.advance(by: .hours(1))
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["Token expires soon"])
        bench.clock.advance(by: .days(1))
        try await bench.alerts.checkRules()
        #expect(bench.titles.count == 2)

        try bench.store.noteCheck(ofToken: id, at: bench.clock.now, .ok, expiresAt: bench.clock.now + .days(90))
        try await bench.alerts.checkRules()
        #expect(try !bench.active("rule:token-expiring:\(id)"))

        try bench.store.noteCheck(ofToken: id, at: bench.clock.now, .rejected)
        try await bench.alerts.checkRules()
        #expect(bench.titles.last == "Token refused")
    }

    @Test func aProblemThatCannotBeCheckedIsNotForgotten() async throws {
        let bench = try await Bench()
        try bench.token("shop")
        let repo = try #require(try bench.store.repos().first)
        bench.github.change { $0.publicRepos = ["o/shop"] }
        await bench.checks.checkDue()
        bench.containers.change { $0.images = [] }
        try await bench.alerts.checkRules()
        let keys = ["rule:repo-public:\(repo.id)", "rule:image-missing:\(repo.imageID)"]
        #expect(try bench.titles.count == 2 && keys.allSatisfy(bench.active))

        // After a restart nobody knows yet who can open a pull request, and
        // Apple's service is still off.
        bench.containers.hooks[.images] = { throw ContainerError.failed("Connection invalid") }
        let alerts = bench.restarted()
        try await alerts.checkRules()
        #expect(try bench.titles.count == 2 && keys.allSatisfy(bench.active))

        bench.containers.hooks[.images] = nil
        try await alerts.checkRules()
        #expect(bench.titles.count == 2, "it is the same problem as before")
    }

    @Test func aMessageThatFailedIsSentAtTheNextCheck() async throws {
        let bench = try await Bench()
        let id = try bench.token()
        try bench.store.noteCheck(ofToken: id, at: bench.clock.now, .rejected)
        bench.notifier.hooks["iPhone"] = { throw PushError.unreachable("down") }
        try await bench.alerts.checkRules()
        #expect(try !bench.active("rule:token-rejected:\(id)"))
        bench.notifier.hooks["iPhone"] = nil
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["Token refused"])
    }

    @Test func aMissingImageIsSentWhenARepositoryNeedsItButNotShown() async throws {
        let bench = try await Bench()
        let node = try bench.store.addImage(ImageRecipe(name: "node", baseImage: "node:24"), at: bench.clock.now)
        var repo = RepoSettings(owner: "o", name: "r", label: "mac", imageId: node, enabled: false)
        let id = try bench.store.addRepo(repo, at: bench.clock.now)
        try await bench.alerts.checkRules()
        #expect(bench.titles.isEmpty)

        repo.enabled = true
        try bench.store.updateRepo(id, repo)
        try await bench.alerts.checkRules()
        #expect(bench.notifier.sent.map(\.body) == ["The image “node” is missing. Build it under Runner Images."])
        #expect(try await bench.alerts.problems().isEmpty)

        try bench.store.deleteRepo(id)
        try await bench.alerts.checkRules()
        #expect(try !bench.active("rule:image-missing:\(node)"))
    }

    @Test func theAppSeesTokenAndImageProblems() async throws {
        let bench = try await Bench()
        #expect(try await bench.alerts.problems().isEmpty)
        let now = bench.clock.now
        for (name, status, expiry): (String, Token.Status, Date?) in [
            ("a-bad", .rejected, nil), ("b-soon", .ok, now + .days(38)), ("c-gone", .rejected, now), ("d-far", .ok, now + .days(60)),
        ] {
            let id = try bench.token(name)
            try bench.store.noteCheck(ofToken: id, at: now, status, expiresAt: expiry)
        }
        let image = try bench.store.image(1)
        let build = try bench.store.startBuild(of: image, at: now)
        try bench.store.finishBuild(build, at: now, .failed, log: "")
        bench.clock.advance(by: .days(31))

        let problems = try await bench.alerts.problems()
        #expect(problems.map(\.kind) == [.tokenRejected, .tokenExpiring, .tokenExpiring, .buildFailed, .imageOld])
        #expect(problems.map(\.level) == [.error, .warning, .error, .error, .warning])
        #expect(problems.map(\.about) == [1, 2, 3, 1, 1])
        #expect(problems.prefix(3).map(\.text) == [
            "GitHub refused the token “a-bad”. Jobs wait until you replace it.",
            "The token “b-soon” expires in 7 days, on \(day(38)).",
            "The token “c-gone” expired on \(day(0)). Jobs wait until you replace it.",
        ])
        #expect(problems.last?.text == "The image “ubuntu” is 31 days old. GitHub refuses runners that are too old. Rebuild it.")
        #expect(bench.titles.isEmpty)
    }

    @Test func theDaysOfATokenAreCountedByTheCalendar() async throws {
        // It is 08:00.
        let bench = try await Bench()
        let id = try bench.token()
        for (left, text): (Duration, String?) in [
            (.days(14) + .seconds(1), nil),
            (.days(14), "The token “main” expires in 14 days, on \(day(14))."),
            (.hours(41), "The token “main” expires in 2 days, on \(day(2))."),
            (.hours(39), "The token “main” expires tomorrow, on \(day(1))."),
            (.hours(15), "The token “main” expires today."),
            (.zero, "The token “main” expired on \(day(0)). Jobs wait until you replace it."),
        ] {
            try bench.store.noteCheck(ofToken: id, at: t0, .ok, expiresAt: bench.clock.now + left)
            #expect(try await bench.alerts.problems().map(\.text) == (text.map { [$0] } ?? []))
        }
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["Token expired"])
    }

    @Test func aTokenThatNobodyUsesAlarmsNobody() async throws {
        let bench = try await Bench()
        let id = try bench.token("off", enabled: false, savedAgo: .days(200))
        for status: Token.Status in [.ok, .rejected] {
            try bench.store.noteCheck(ofToken: id, at: t0, status, expiresAt: status == .ok ? nil : t0)
            #expect(try await bench.alerts.problems().isEmpty)
        }
        bench.vault.lockItems()
        #expect(try await bench.alerts.problems().isEmpty)
    }

    @Test func aTokenThatNeverExpiresGetsOldAfterNinetyDays() async throws {
        let bench = try await Bench()
        let id = try bench.token(savedAgo: .days(90))
        #expect(try await bench.alerts.problems().isEmpty)
        bench.clock.advance(by: .days(30))
        let text = "The token “main” never expires and is 120 days old. Replace it now and then."
        #expect(try await bench.alerts.problems().filter { $0.kind != .imageOld } == [Problem(.tokenOld, .warning, text, about: id)])

        try await bench.secrets.save("ghp_new", for: id)
        #expect(try await bench.alerts.problems().filter { $0.kind == .tokenOld }.isEmpty)
    }

    @Test func tokensThatMacOSKeepsAreOneProblem() async throws {
        let bench = try await Bench()
        let id = try bench.token("a")
        bench.vault.lockItems()
        let one = "macOS keeps the token “a” from the runner, most likely after an update. Jobs wait until you allow it."
        #expect(try await bench.alerts.problems() == [Problem(.tokenLocked, .error, one, about: id)])
        for name in ["b", "c"] { try bench.token(name) }
        bench.vault.lockItems()
        let all = "macOS keeps 3 tokens from the runner, most likely after an update. Jobs wait until you allow it."
        #expect(try await bench.alerts.problems() == [Problem(.tokenLocked, .error, all)])
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["macOS keeps a token back"])

        try await bench.secrets.unlock()
        #expect(try await bench.alerts.problems().isEmpty)
    }

    @Test func whatIsWrongWithATokenIsNotToldAgainAfterMacOSKeptIt() async throws {
        let bench = try await Bench()
        let id = try bench.token("a")
        try bench.store.noteCheck(ofToken: id, at: bench.clock.now, .rejected)
        try await bench.alerts.checkRules()
        // An update: the new engine has read no token yet.
        bench.vault.lockItems()
        let secrets = Secrets(store: bench.store, vault: bench.vault, clock: bench.clock)
        let alerts = bench.restarted(with: secrets)
        try await alerts.checkRules()
        try await secrets.unlock()
        try await alerts.checkRules()
        #expect(bench.titles == ["Token refused", "macOS keeps a token back"])
    }

    @Test func aTokenThatIsGoneHasToBePastedAgain() async throws {
        let bench = try await Bench()
        let id = try bench.token()
        try bench.store.noteCheck(ofToken: id, at: t0, .rejected)
        bench.vault.change { $0.items = [:] }
        let text = "The token “main” is not in the keychain any more. Paste it again."
        #expect(try await bench.alerts.problems() == [Problem(.tokenMissing, .error, text, about: id)])
    }

    @Test func aTokenWithoutAPermissionSaysWhichOne() async throws {
        let bench = try await Bench()
        let id = try bench.token()
        bench.github.change { $0.lacking = ["o/main": .administration] }
        await bench.checks.checkDue()
        let text = "The token “main” may not register runners in o/main. Give it “Administration: Read and write” on GitHub."
        #expect(try await bench.alerts.problems() == [Problem(.tokenRejected, .error, text, about: id)])
    }

    @Test func aPublicRepositoryIsNoProblemOnceTheUserDecided() async throws {
        let bench = try await Bench()
        for name in ["shop", "site", "docs"] { try bench.token(name) }
        let repos = try bench.store.repos()
        bench.github.change { ($0.publicRepos, $0.approvedRepos) = (["o/shop", "o/site"], ["o/site"]) }
        await bench.checks.checkDue()
        #expect(try await bench.alerts.problems().map(\.about) == [repos.first { $0.name == "shop" }?.id])
        try bench.store.acceptPublic(try #require(repos.first { $0.name == "shop" }).id)
        #expect(try await bench.alerts.problems().isEmpty)
        try await bench.alerts.checkRules()
        #expect(bench.notifier.sent.isEmpty)
    }

    @Test func aPublicRepositoryIsToldOnceAWeek() async throws {
        let bench = try await Bench()
        try bench.token("shop")
        let repo = try #require(try bench.store.repos().first)
        bench.github.change { $0.publicRepos = ["o/shop"] }
        await bench.checks.checkDue()
        let text = "o/shop is public. This Mac runs no pull requests from forks until GitHub asks you about each one."
        #expect(try await bench.alerts.problems() == [Problem(.repoPublic, .warning, text, about: repo.id)])

        for day in 0...7 {
            try await bench.alerts.checkRules()
            #expect(bench.notifier.sent.map(\.priority) == Array(repeating: .normal, count: day < 7 ? 1 : 2))
            bench.clock.advance(by: .days(1))
        }
        try bench.store.updateRepo(repo.id, RepoSettings(owner: "o", name: "shop", label: "mac", tokenId: 1, imageId: 1, enabled: false))
        #expect(try await bench.alerts.problems().isEmpty)
    }

    @Test(arguments: [Duration.seconds(10), .seconds(30)])
    func hostPressureNeedsReadingsThatSpanFourMinutes(step: Duration) async throws {
        let bench = try await Bench()
        try bench.settings { $0.pressure = true }
        let needed = Int(240 / step.seconds) + 1
        for _ in 1..<needed { try bench.hostReading(after: step, .warn) }
        try await bench.alerts.checkRules()
        #expect(bench.titles.isEmpty)

        try bench.hostReading(after: step, .critical)
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["Mac is short of RAM"])
        #expect(bench.notifier.sent.first?.body == "This Mac has been short of RAM for 5 minutes. Allow fewer jobs at the same time, or less RAM for each.")
        #expect(try await bench.alerts.problems().isEmpty)

        try bench.hostReading(after: step, .normal)
        try await bench.alerts.checkRules()
        #expect(try !bench.active("rule:host-pressure"))
    }

    @Test func oldPressureReadingsAndAQuietSettingSendNothing() async throws {
        let bench = try await Bench()
        for _ in 0..<12 { try bench.hostReading(after: .seconds(30), .critical) }
        try await bench.alerts.checkRules()
        #expect(bench.titles.isEmpty)

        try bench.settings { $0.pressure = true }
        bench.clock.advance(by: .seconds(61))
        try await bench.alerts.checkRules()
        #expect(bench.titles.isEmpty)
    }

    @Test(arguments: [Duration.seconds(10), .seconds(30)])
    func aStuckWorkerNeedsReadingsThatSpanNinetySeconds(step: Duration) async throws {
        let bench = try await Bench()
        let needed = Int(90 / step.seconds) + 1
        for _ in 1..<needed { try bench.reading(after: step) }
        try await bench.alerts.checkRules()
        #expect(bench.titles.isEmpty)

        try bench.reading(after: step)
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["A job may be frozen"])
        let problem = try #require(try await bench.alerts.problems().first)
        #expect(problem.kind == .workerStuck)
        #expect(problem.text.hasPrefix("A job has used 99% of its 1 GB of RAM since "))
        #expect(problem.text.hasSuffix("It may be frozen. Look at it, and stop it when nothing moves."))

        try bench.reading(usedMiB: 400)
        try await bench.alerts.checkRules()
        #expect(try !bench.active("rule:stuck:gha-1-7"))
        #expect(try await bench.alerts.problems().isEmpty)
    }

    @Test func aWorkerWithOneLowReadingOrAnIdleCPUIsNotStuck() async throws {
        let bench = try await Bench()
        for index in 0..<6 {
            try bench.reading(usedMiB: index == 3 ? 963 : 1018)
            try bench.reading(after: .zero, "gha-1-5", cpu: 8)
            try bench.reading(after: .zero, "gha-1-6", cpu: nil)
        }
        #expect(try await bench.alerts.problems().isEmpty)
    }

    @Test func aVMWithNoRecentReadingsIsNotStuck() async throws {
        let bench = try await Bench()
        for _ in 0..<4 { try bench.reading() }
        bench.clock.advance(by: .seconds(61))
        #expect(try await bench.alerts.problems().isEmpty)
    }

    @Test func withoutAPhoneNothingIsSentAndNothingIsMarkedAsSent() async throws {
        let bench = try await Bench()
        try bench.store.removePhone(1)
        let id = try bench.token()
        try bench.store.noteCheck(ofToken: id, at: bench.clock.now, .rejected)
        try bench.event(.vmFailed)
        try await bench.alerts.pollEvents()
        try await bench.alerts.checkRules()
        #expect(bench.titles.isEmpty)
        #expect(try await bench.alerts.problems().map(\.kind) == [.tokenRejected])

        // A phone hears of what holds now, but not of what is over.
        try bench.store.addPhone(FakePhone("iPhone").pass, at: bench.clock.now)
        try await bench.alerts.pollEvents()
        try await bench.alerts.checkRules()
        #expect(bench.titles == ["Token refused"])
    }
}

private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while !condition() {
        try #require(ContinuousClock.now < deadline, "timed out")
        try await Task.sleep(for: .milliseconds(2))
    }
}

/// So many days after `t0`, as the region of this Mac writes it.
private func day(_ days: Int) -> String { (t0 + .days(days)).day(in: .gmt) }

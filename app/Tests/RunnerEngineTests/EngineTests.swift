import Foundation
import RunnerKit
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

/// A whole engine with a fake GitHub and fake VMs. The image of its database is
/// built already.
final class RunningEngine: Sendable {
    let folder = URL(filePath: "/tmp/ghr-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    let paths: EnginePaths
    let store: Store
    let vault = FakeVault()
    let github = FakeGitHub()
    let containers: FakeContainers
    let notifier = FakeNotifier()
    private let signals: AsyncStream<Void>.Continuation
    private let life: Task<Void, any Error>

    /// `subfolder` makes the path of the data a hard one. `door` lets other
    /// Macs in.
    init(
        clock: any EngineClock, subfolder: String = "", door: any RemoteLogin = FakeRemoteLogin(), prepare: (Store) throws -> Void = { _ in }
    ) throws {
        paths = EnginePaths(data: folder.appending(path: subfolder, directoryHint: .isDirectory))
        try paths.createFolder()
        store = try Store(path: paths.database.path)
        try prepare(store)
        containers = FakeContainers(clock: clock, images: [try store.images()[0].tag])
        for token in try store.tokens() { try vault.keep("secret-\(token.id)", for: token.id, in: store) }
        let engine = Engine(
            paths: paths, store: store, vault: vault, version: "1.2.3", machine: MachineInfo(name: "Runner Mac", cores: 8, memoryBytes: 16 << 30),
            github: github, containers: containers, mac: FakeMac(), notifier: notifier, guests: .made(up: paths, door), clock: clock)
        let (stops, signals) = AsyncStream<Void>.makeStream()
        self.signals = signals
        life = Task { try await engine.run(until: stops) }
    }

    deinit {
        life.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    func stop() { signals.yield() }
    func ended() async throws { try await life.value }
    var lifecycle: [String] {
        get throws { try store.events(EventQuery(group: .runner), limit: 20).map(\.text).reversed() }
    }
    var hasSockets: Bool { [paths.socket, paths.watchSocket].contains(where: FileManager.default.fileExists) }
}

@Suite struct EngineTests {
    let clock = FakeClock(t0)

    /// An engine whose one job runs.
    private func busy() async throws -> RunningEngine {
        let engine = try RunningEngine(clock: clock) { try $0.addRepo("octo-org/app") }
        engine.github.queue(1, in: "octo-org/app")
        try await eventually("the job starts") {
            // The first poll may have come before the job.
            clock.advance(by: .seconds(1))
            return engine.containers.now.vms.count == 1
        }
        return engine
    }

    @Test func stopsAtOnceWhenNothingRuns() async throws {
        let engine = try RunningEngine(clock: clock)
        try await eventually("the sockets are there") { engine.hasSockets }
        #expect(try engine.store.lastStart() == t0)
        engine.stop()
        try await engine.ended()
        #expect(!engine.hasSockets)
        #expect(try engine.lifecycle == ["started 1.2.3", "drain started", "drain finished", "stopped"])
        let runs = try engine.store.use { try $0.rows("SELECT ended_at IS NOT NULL FROM app_runs") { $0[0] as Bool } }
        #expect(runs == [true])
    }

    @Test func theFirstStopWaitsForTheJobs() async throws {
        let engine = try await busy()
        engine.stop()
        try await eventually("the drain starts") { try engine.lifecycle.contains("drain started") }
        engine.github.queue(2, in: "octo-org/app")
        for _ in 0..<20 {
            clock.advance(by: .seconds(10))
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(try engine.lifecycle.last == "drain started")
        #expect(engine.containers.now.started.count == 1, "a stopping runner takes no job")

        engine.github.finish(1, "success")
        engine.containers.end(engine.containers.now.vms[0].name)
        try await eventually("the drain ends") {
            clock.advance(by: .seconds(1))
            return try engine.lifecycle.last == "stopped"
        }
        try await engine.ended()
        #expect(try engine.store.finishedJobs(limit: 9).map(\.result) == [.success])
    }

    @Test func theSecondStopLeavesTheVMsAlone() async throws {
        let engine = try await busy()
        engine.stop()
        try await eventually("the drain starts") { try engine.lifecycle.contains("drain started") }
        engine.stop()
        try await engine.ended()
        #expect(engine.containers.now.vms.count == 1 && engine.containers.now.stopped.isEmpty)
        #expect(try engine.store.openJobs().count == 1)
        #expect(try engine.lifecycle == ["started 1.2.3", "drain started", "stopped"])
    }

    @Test func forgetsWhatIsTooOld() async throws {
        let engine = try RunningEngine(clock: clock) { store in
            let repo = try store.addRepo("octo-org/app")
            try store.addJob(1, of: repo, at: t0 - .days(366), "success")
            try store.addJob(2, of: repo, at: t0 - .days(364), "success")
            for days in [31, 29] {
                try store.addSamples(
                    host: HostSample(at: t0 - .days(days), pressure: .normal, freePercent: 50, swapUsedBytes: 0, runningVMs: 0, cpuPercent: nil),
                    vms: [])
            }
        }
        try await eventually("the old rows are gone") {
            try engine.store.finishedJobs(limit: 9).map(\.githubID) == [2]
                && engine.store.hostSamples(since: t0 - .days(40)).filter { $0.at < t0 }.count == 1
        }
    }

    @Test func itDoesNotRunWhenNoAppCanReachIt() async throws {
        let engine = try RunningEngine(clock: clock) { _ in }
        try await eventually("the sockets are there") { engine.hasSockets }
        let folder = engine.folder.appending(path: String(repeating: "x", count: 100), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try Store.empty()
        let unreachable = Engine(
            paths: EnginePaths(data: folder), store: store, vault: FakeVault(), version: "", machine: .this, github: FakeGitHub(),
            containers: FakeContainers(clock: clock), mac: FakeMac(), notifier: FakeNotifier(),
            guests: .made(up: EnginePaths(data: folder)), clock: clock)
        await #expect(throws: (any Error).self) { try await unreachable.run(until: AsyncStream { _ in }) }
        #expect(try store.use { try $0.row("SELECT ended_at IS NOT NULL FROM app_runs") { $0[0] as Bool } } == true)
    }
}

/// The app's own link, against the engine.
@MainActor @Suite struct AppWithEngineTests {
    private func online(_ engine: RunningEngine) async throws -> MachineLink {
        let link = MachineLink(Machine(route: .thisMac), enginePath: engine.paths.socket)
        link.start()
        try await eventually("online") { link.isOnline }
        return link
    }

    private func refusal<Answer>(_ link: MachineLink, _ call: EngineCall<Answer>) async -> String? {
        do throws(RequestError) {
            _ = try await link.ask(call)
            return nil
        } catch {
            return error.sentence
        }
    }

    @Test func setsUpARunnerFromNothing() async throws {
        let engine = try RunningEngine(clock: SystemClock())
        let link = try await online(engine)
        defer { link.stop() }
        #expect(link.name == "Runner Mac" && link.snapshot?.version == "1.2.3")
        #expect(link.snapshot?.needs == .repo)

        let token = try await link.ask(.addToken(TokenDraft(name: "work", secret: " github_pat_one ")))
        #expect(token.accepted)
        #expect(await refusal(link, .addToken(TokenDraft(name: "work", secret: "x"))) != nil, "the name is taken")
        let image = try await link.ask(.addImage(ImageRecipe(name: "node", baseImage: "node:24-bookworm", extraPackages: ["zip"])))
        #expect(try await link.ask(.updateImage(image.id, ImageRecipe(name: "node", baseImage: "node:26-bookworm"))).id == image.id)
        let settings = RepoSettings(owner: "octo-org", name: "app", label: "mac-mini", tokenId: token.id, imageId: image.id)
        _ = try await link.ask(.addRepo(settings))
        let repo = try #require(try await link.ask(.repos).repos.first)
        #expect(repo.settings == settings)

        engine.github.change { $0.expiry = Date(timeIntervalSince1970: 1_900_000_000) }
        #expect(try await link.ask(.checkToken(token.id)).message.contains("2030"))
        #expect(try await link.ask(.replaceToken(token.id, secret: "github_pat_two")).accepted)
        #expect(engine.vault.secrets == ["github_pat_two"])
        let known = try await link.ask(.tokens).tokens
        #expect(known.map(\.name) == ["work"] && known[0].usedBy == ["octo-org/app"] && known[0].lastStatus == .ok)

        let build = try await link.ask(.build(image: image.id))
        try await eventually("the image is built") { try await link.ask(.buildLog(build.id)).done }
        #expect(try await link.ask(.buildLog(build.id)).text.contains("step 1/1"))
        let images = try await link.ask(.images)
        let node = try #require(images.images.first { $0.id == image.id })
        #expect(node.built && !node.changed && node.recipe.baseImage == "node:26-bookworm" && images.builds.map(\.status) == [.ok])
        try await eventually("nothing is missing") { link.snapshot?.needs == nil }

        #expect(await refusal(link, .deleteToken(token.id))?.contains("octo-org/app") == true)
        #expect(await refusal(link, .deleteImage(image.id))?.contains("octo-org/app") == true)
        _ = try await link.ask(.updateRepo(repo.id, RepoSettings(owner: "octo-org", name: "app", label: "mac-mini", imageId: 1, enabled: false)))
        try await eventually("the app hears of it") { link.snapshot?.needs == .switch }
        _ = try await link.ask(.deleteToken(token.id))
        _ = try await link.ask(.deleteImage(image.id))
        _ = try await link.ask(.deleteRepo(repo.id))
        #expect(try await link.ask(.repos).repos.isEmpty)
        #expect(try await link.ask(.tokens).tokens.isEmpty)
        #expect(try await link.ask(.images).images.count == 1)

        let texts = try await link.ask(.events(EventQuery(group: .setup))).events.map(\.text)
        #expect(texts.contains("added token work") && texts.contains("deleted the image node"))
        #expect(!texts.contains { $0.contains("github_pat") })
    }

    @Test func savesTheSettings() async throws {
        let engine = try RunningEngine(clock: SystemClock())
        let link = try await online(engine)
        defer { link.stop() }
        let run = RunSettings(maxVms: 3, memory: "5g", cpus: 6, pollSeconds: 30)
        _ = try await link.ask(.save(run))
        #expect(try await link.ask(.runSettings) == run)
        try await eventually("the app hears of it") { link.snapshot?.slots == 3 }
        #expect(await refusal(link, .save(RunSettings(maxVms: 0))) != nil)

        let alerts = AlertSettings(pressure: true, imageUpdated: false)
        _ = try await link.ask(.save(alerts))
        #expect(try await link.ask(.alertSettings) == alerts)
        _ = try await link.ask(.addPhone(FakePhone("My iPhone").pass))
        #expect(try await link.ask(.phones).phones.map(\.name) == ["My iPhone"])
        #expect(engine.notifier.phones == ["My iPhone"])
    }

    @Test func watchesAndCancelsAJob() async throws {
        let github = "octo-org/app"
        let engine = try RunningEngine(clock: SystemClock()) { try $0.addRepo("octo-org/app") }
        engine.github.queue(7, in: github, workflow: "Tests", branch: "fix/login")
        engine.github.report(
            JobReport(state: .queued, steps: [JobSteps.Step(number: 1, name: "Set up job", result: .running, startedAt: t0)]), for: 7)
        let link = try await online(engine)
        defer { link.stop() }
        try await eventually("the job runs") { link.snapshot?.running.first?.jobId != nil }
        let running = try #require(link.snapshot?.running.first)
        #expect(running.repo == github && running.workflow == "Tests" && running.branch == "fix/login")
        let id = try #require(running.jobId)

        #expect(try await link.ask(.jobs(JobQuery(result: .running))).jobs.map(\.id) == [id])
        #expect(try await link.ask(.job(id)).githubUrl?.absoluteString.contains("octo-org/app/actions/runs/70") == true)
        #expect(try await link.ask(.steps(job: id)).steps.map(\.name) == ["Set up job"])
        #expect(try await link.ask(.series(.hour)).to > .now - 60)

        _ = try await link.ask(.cancel(job: id))
        #expect(engine.github.now.cancelledRuns == [70] && engine.containers.now.vms.isEmpty)
        try await eventually("the app hears of it") { link.snapshot?.running.isEmpty == true && link.snapshot?.recent.first?.result == .stopped }
        #expect(try await link.ask(.cancel(job: id)).message == "The job had already finished.")
        #expect(try await link.ask(.jobs(JobQuery(repoId: running.repoId, result: .stopped))).jobs.map(\.id) == [id])
        #expect(try await link.ask(.events(EventQuery(group: .jobs))).events.contains { $0.text.contains("Tests of octo-org/app") })
    }

    @Test func noticesThatTheEngineStopped() async throws {
        let first = try RunningEngine(clock: SystemClock())
        let link = try await online(first)
        defer { link.stop() }
        first.stop()
        try await first.ended()
        try await eventually("offline") { link.failure == .engineStopped }
        #expect(await refusal(link, .repos) == "The runner does not answer, so nothing changed. Try again when it is back.")
    }
}

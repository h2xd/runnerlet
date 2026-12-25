import Foundation
import RunnerWire
import Synchronization
import Testing

@testable import EngineFakes
@testable import RunnerEngine

/// A builder on a fresh database, which has one image, "ubuntu".
private struct Bench {
    let folder: URL
    let store: Store
    let clock = FakeClock()
    let github = FakeGitHub()
    let containers: FakeContainers
    let scheduler: Scheduler
    let builder: ImageBuilder

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ghr-images-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try Store(path: folder.appending(path: "db").path)
        containers = FakeContainers(clock: clock)
        let secrets = Secrets(store: store, vault: FakeVault(), clock: clock)
        scheduler = Scheduler(
            store: store, secrets: secrets, checks: TokenChecks(store: store, secrets: secrets, github: github, clock: clock), github: github,
            containers: containers, clock: clock)
        builder = ImageBuilder(
            store: store, scheduler: scheduler, github: github, containers: containers, clock: clock, folder: folder, listLimit: .milliseconds(300))
    }

    /// Returns the log of the build once it is over.
    @discardableResult
    func wait(for build: Build.ID) async throws -> String {
        try await waitUntil { try await builder.log(of: build).done }
        return try await builder.log(of: build).text
    }

    @discardableResult
    func build(_ image: Int64 = 1) async throws -> String { try await wait(for: builder.startBuild(of: image)) }

    func state(_ image: Int64 = 1) async throws -> ImageState { try #require(try await builder.states().first { $0.id == image }) }

    func row(_ build: Build.ID) throws -> Build { try #require(try store.builds(limit: 100).first { $0.id == build }) }

    func events() throws -> [EventsPage.Event] { try store.events(after: 0, limit: 100) }

    func change(_ edit: (inout ImageRecipe) -> Void) throws {
        var recipe = try store.image(1).recipe
        edit(&recipe)
        try store.updateImage(1, recipe, at: clock.now)
    }

    func addRepo(image: Int64 = 1) throws -> Int64 {
        try store.addRepo(RepoSettings(owner: "o", name: "r", label: "mac", imageId: image), at: clock.now)
    }

    /// Makes every build wait until the returned gate is finished.
    func holdBuilds() -> AsyncStream<Void>.Continuation {
        let (stream, gate) = AsyncStream<Void>.makeStream()
        containers.hooks[.build] = {
            for await _ in stream {}
            try Task.checkCancellation()
        }
        return gate
    }
}

private func waitUntil(_ condition: () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while try await !condition() {
        try #require(ContinuousClock.now < deadline, "timed out")
        try await Task.sleep(for: .milliseconds(2))
    }
}

struct ImageBuilderTests {
    @Test func aBuildIsRecordedWithItsLogAndImage() async throws {
        let bench = try Bench()
        bench.containers.change { $0.buildOutput = "step 1\nstep 2\n" }
        try bench.change { $0.extraPackages = ["zstd", "g++"] }

        let id = try await bench.builder.startBuild(of: 1)
        #expect(try bench.row(id).imageId == 1)
        let log = try await bench.wait(for: id)

        #expect(log.hasPrefix("manual build of the image ubuntu from "))
        #expect(log.contains("runner version 2.338.2\nstep 1\nstep 2\nbuild ok: digest-1\n"))
        #expect(try bench.row(id).status == .ok)
        #expect(try bench.row(id).runnerVersion == "2.338.2")
        let spec = try #require(bench.containers.now.builds.first)
        #expect(spec.tag == "gh-runner-image:1")
        #expect(spec.extraPackages == ["zstd", "g++"])
        #expect(try Data(contentsOf: spec.folder.appending(path: "Dockerfile")) == Data(PackageResources.Dockerfile))
        #expect(spec.folder.lastPathComponent == "build")
        #expect(bench.containers.now.builderStops == 1)
        #expect(try bench.events().map(\.kind) == [.imageUpdated])
        #expect(try await bench.state() == ImageState(
            id: 1, built: true, builtAt: bench.clock.now, changed: false, building: false, lastBuildID: id, lastFailed: false))
    }

    @Test func aFailedBuildStopsTheBuilderAndLetsJobsStartAgain() async throws {
        let bench = try Bench()
        bench.containers.hooks[.build] = { throw ContainerError.failed("apt-get exited 100\nmore detail") }
        bench.containers.hooks[.stopBuilder] = { throw ContainerError.notFound }

        let id = try await bench.builder.startBuild(of: 1)
        let log = try await bench.wait(for: id)

        #expect(log.contains("build ended: apt-get exited 100"))
        #expect(!log.contains("builder stop"))
        #expect(try bench.row(id).status == .failed)
        #expect(bench.containers.now.builderStops == 1)
        #expect(try bench.events().map(\.text) == ["the build of the image “ubuntu” failed: apt-get exited 100"])
        #expect(await !bench.scheduler.takesNoJobs)
    }

    @Test(arguments: ["", "2.0.0; rm -rf /", "latest"])
    func anOddRunnerVersionNeverReachesTheBuild(version: String) async throws {
        let bench = try Bench()
        bench.github.change { $0.runnerVersion = version }
        let log = try await bench.build()
        #expect(log.contains("odd runner version"))
        #expect(bench.containers.now.builds.isEmpty)
        #expect(bench.containers.now.builderStops == 1)
    }

    @Test func oneImageIsBuiltAtATimeAndNoJobStartsMeanwhile() async throws {
        let bench = try Bench()
        let gate = bench.holdBuilds()
        let id = try await bench.builder.startBuild(of: 1)

        await #expect(throws: BuildError.self) { try await bench.builder.startBuild(of: 1) }
        await #expect(throws: BuildError.self) { try await bench.builder.delete(1) }
        try await waitUntil { try await bench.builder.log(of: id).text.contains("step 1/1") }
        #expect(try await !bench.builder.log(of: id).done)
        #expect(await bench.scheduler.takesNoJobs)
        #expect(try await bench.state().building)

        gate.finish()
        try await bench.wait(for: id)
        #expect(await !bench.scheduler.takesNoJobs)
        try await bench.build()
    }

    @Test func aBuiltImageIsBuiltAgainAfterAWeekWhenNoVMRuns() async throws {
        let bench = try Bench()
        try await bench.build()
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 1)

        bench.clock.advance(by: .days(7))
        try await bench.containers.run(VMSpec(name: "gha-1-1-000000", image: "x", memory: "1g", cpus: 1, jitConfig: ""))
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 1)
        #expect(await !bench.scheduler.takesNoJobs)

        bench.containers.end("gha-1-1-000000")
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 2)
        #expect(try bench.events().last?.text == "the image “ubuntu” updated itself, with runner 2.338.2")
    }

    @Test func aFailedBuildWaitsADayButANewRecipeIsDueAtOnce() async throws {
        let bench = try Bench()
        try await bench.build()
        bench.containers.hooks[.build] = { throw ContainerError.failed("boom") }

        bench.clock.advance(by: .hours(1))
        try bench.change { $0.name = "renamed" }
        #expect(try await !bench.state().changed)
        try bench.change { $0.extraPackages = ["zstd"] }
        #expect(try await bench.state().changed)
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 2)
        #expect(try await bench.state().lastFailed)

        bench.clock.advance(by: .hours(23))
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 2)
        bench.clock.advance(by: .hours(1))
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 3)

        bench.clock.advance(by: .minutes(5))
        try bench.change { $0.extraPackages = ["xz-utils"] }
        bench.containers.hooks[.build] = nil
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 4)
        #expect(try await !bench.state().changed)
        #expect(try await !bench.state().lastFailed)
    }

    @Test func aMissingImageIsNotedOnceAndWaitsForTheUser() async throws {
        let bench = try Bench()
        await bench.builder.buildDueImage()
        #expect(try bench.events().isEmpty)

        _ = try bench.addRepo()
        await bench.builder.buildDueImage()
        await bench.builder.buildDueImage()
        #expect(try bench.events().map(\.text) == ["the image “ubuntu” is missing, build it under Runner Images"])
        #expect(try bench.events().map(\.kind) == [.setup])
        #expect(try bench.store.alertState("imagebuild.image-missing-event:1").active)
        #expect(bench.containers.now.builds.isEmpty)
    }

    @Test func buildsThatACrashLeftOpenAreFailed() async throws {
        let bench = try Bench()
        let left = try bench.store.startBuild(of: bench.store.image(1), at: bench.clock.now)
        try await bench.build()
        #expect(try bench.row(left).status == .failed)
        #expect(try await bench.builder.log(of: left).text == "\n[the app stopped during this build]\n")
    }

    @Test func theRunLoopChecksEveryFiveMinutes() async throws {
        let bench = try Bench()
        let run = Task { await bench.builder.run() }
        try await waitUntil { bench.clock.sleepers == 1 }
        bench.containers.change { $0.images = [BuiltImage(tag: "gh-runner-image:1", digest: "x", createdAt: bench.clock.now - .days(7))] }
        bench.clock.advance(by: .minutes(5))
        try await waitUntil { bench.containers.now.builds.count == 1 }
        run.cancel()
        await run.value
    }

    @Test(arguments: [false, true])
    func stoppingTheEngineStopsABuildAndTheBuilder(automatic: Bool) async throws {
        let bench = try Bench()
        let gate = bench.holdBuilds()
        defer { gate.finish() }
        if automatic {
            bench.containers.change { $0.images = [BuiltImage(tag: "gh-runner-image:1", digest: "x", createdAt: bench.clock.now - .days(8))] }
        }
        let run = Task { await bench.builder.run() }
        if !automatic {
            try await waitUntil { bench.clock.sleepers == 1 }
            _ = try await bench.builder.startBuild(of: 1)
        }
        try await waitUntil { bench.containers.now.builds.count == 1 }

        run.cancel()
        await run.value

        let row = try #require(try bench.store.builds(limit: 1).first)
        #expect(row.status == .failed)
        #expect(try bench.store.buildLog(row.id).text.contains("build ended: the runner stopped"))
        #expect(bench.containers.now.builderStops == 1)
        await #expect(throws: Invalid.self) { try await bench.builder.startBuild(of: 1) }
    }

    @Test func theUserCanStopABuild() async throws {
        let bench = try Bench()
        let gate = bench.holdBuilds()
        defer { gate.finish() }
        await bench.builder.stopBuild()
        let build = try await bench.builder.startBuild(of: 1)
        try await waitUntil { bench.containers.now.builds.count == 1 }
        #expect(await bench.builder.isBuilding)

        await bench.builder.stopBuild()
        #expect(await !bench.builder.isBuilding, "it is over when the answer comes")
        #expect(try bench.row(build).status == .stopped && bench.containers.now.builderStops == 1)
        #expect(try bench.store.buildLog(build).text.contains("build ended: someone stopped it"))
        #expect(try bench.events().map(\.kind) == [.setup], "it is no failure")
        #expect(try await !bench.state().lastFailed)

        // The next one is a build like any other.
        bench.containers.hooks[.build] = nil
        #expect(try await bench.build().contains("build ok"))
    }

    /// The user had a reason, so the runner does not start over at once.
    @Test func aBuildThatWasStoppedStartsAgainOnItsOwnADayLater() async throws {
        let bench = try Bench()
        try await bench.build()
        bench.clock.advance(by: .days(8))
        let gate = bench.holdBuilds()
        defer { gate.finish() }
        let due = Task { await bench.builder.buildDueImage() }
        try await waitUntil { bench.containers.now.builds.count == 2 }
        await bench.builder.stopBuild()
        await due.value
        bench.containers.hooks[.build] = nil
        bench.clock.advance(by: .hours(23))
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 2)
        bench.clock.advance(by: .hours(1))
        await bench.builder.buildDueImage()
        #expect(bench.containers.now.builds.count == 3)
    }

    @Test func aToolThatHangsDoesNotHoldTheAppUp() async throws {
        let bench = try Bench()
        let calls = Mutex(0)
        bench.containers.hooks[.images] = {
            calls.withLock { $0 += 1 }
            try await Task.sleep(for: .seconds(60))
        }
        let sentence = ContainerError.failed("container image gave no answer in 0 seconds")
        await #expect(throws: sentence) { _ = try await bench.builder.states() }
        // The next page does not wait again.
        await #expect(throws: sentence) { _ = try await bench.builder.states() }
        #expect(calls.withLock { $0 } == 1)
        #expect(try await bench.builder.statesInHistory().map(\.id) == [1])

        bench.containers.hooks[.images] = nil
        bench.clock.advance(by: .seconds(15))
        #expect(try await bench.state().built == false)
    }

    @Test func anImageFromBeforeTheHistoryHasItsOwnDate() async throws {
        let bench = try Bench()
        #expect(try await bench.state() == ImageState(id: 1, built: false, changed: false, building: false, lastFailed: false))
        let created = bench.clock.now - .hours(1)
        bench.containers.change { $0.images = [BuiltImage(tag: "gh-runner-image:1", digest: "old", createdAt: created)] }
        bench.clock.advance(by: .minutes(1))
        #expect(try await bench.state().builtAt == created)
    }

    @Test func theImagesOfTheMacAreListedOnceAMinute() async throws {
        let bench = try Bench()
        #expect(try await !bench.state().built)
        bench.containers.change { $0.images = [BuiltImage(tag: "gh-runner-image:1", digest: "x", createdAt: bench.clock.now)] }
        bench.clock.advance(by: .seconds(59))
        #expect(try await !bench.state().built)
        bench.clock.advance(by: .seconds(1))
        #expect(try await bench.state().built)
    }

    @Test func deletingAnImageDeletesWhatWasBuilt() async throws {
        let bench = try Bench()
        let node = try bench.store.addImage(ImageRecipe(name: "node", baseImage: "node:24"), at: bench.clock.now)
        let spare = try bench.store.addImage(ImageRecipe(name: "spare", baseImage: "node:24"), at: bench.clock.now)
        try await bench.build(node)
        let repo = try bench.addRepo(image: node)
        await #expect(throws: (any Error).self) { try await bench.builder.delete(node) }
        #expect(bench.containers.now.images.map(\.tag) == ["gh-runner-image:\(node)"])

        try bench.store.deleteRepo(repo)
        try await bench.builder.delete(node)
        try await bench.builder.delete(spare)
        #expect(bench.containers.now.images.isEmpty)
        #expect(try await bench.builder.states().map(\.id) == [1])
        await #expect(throws: StoreError.self) { try await bench.builder.delete(node) }
    }
}

struct BuildLogBufferTests {
    @Test func theNewestWholeLinesAreKept() {
        let buffer = BuildLogBuffer(cap: 100, every: .seconds(2), clock: FakeClock()) { _ in }
        buffer.line(String(repeating: "a", count: 50))
        #expect(buffer.text == String(repeating: "a", count: 50) + "\n")
        for _ in 0..<10 { buffer.line(String(repeating: "b", count: 30)) }
        buffer.line("THE END")
        #expect(buffer.text.utf8.count <= 100)
        #expect(buffer.text.hasPrefix(BuildLogBuffer.cutMarker + "bbb"))
        #expect(buffer.text.hasSuffix("THE END\n"))
    }

    @Test func theTextIsSavedAtMostOncePerInterval() {
        let clock = FakeClock()
        let saved = Mutex<[String]>([])
        let buffer = BuildLogBuffer(cap: 100, every: .seconds(2), clock: clock) { text in saved.withLock { $0.append(text) } }
        buffer.line("first")
        #expect(saved.withLock(\.self).isEmpty)
        clock.advance(by: .seconds(2))
        buffer.line("second")
        buffer.line("third")
        #expect(saved.withLock(\.self) == ["first\nsecond\n"])
        #expect(buffer.close() == "first\nsecond\nthird\n")
        clock.advance(by: .seconds(2))
        buffer.line("late")
        #expect(saved.withLock(\.self).count == 1)
    }
}

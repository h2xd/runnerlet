import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

private struct Bench {
    let store: Store
    let clock = FakeClock()
    let mac = FakeMac()
    let containers: FakeContainers
    let sampler: Sampler
    let start: Date

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ghr-sampler-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = try Store(path: folder.appending(path: "db").path)
        containers = FakeContainers(clock: clock)
        sampler = Sampler(store: store, containers: containers, mac: mac, clock: clock)
        start = clock.now
        mac.change { $0.memory = MacMemory(pressure: .warn, freePercent: 42, swapUsedBytes: 7) }
    }

    /// The first round, which waits between its two readings of the Mac's CPU.
    @discardableResult
    func first(between: CPUTicks = CPUTicks(busy: 0, idle: 0)) async throws -> Duration {
        async let wait = sampler.sample()
        try await waitUntil { clock.sleepers == 1 }
        mac.change { $0.cpu = between }
        clock.advance(by: .milliseconds(250))
        return await wait
    }

    func vm(_ name: String, cpuSeconds: Int) {
        containers.change { state in
            if !state.vms.contains(where: { $0.name == name }) { state.vms.append(VM(name: name, startedAt: start)) }
            state.usage[name] = VMUsage(name: name, memUsedBytes: 100, memLimitBytes: 1000, cpuTime: .seconds(cpuSeconds))
        }
    }

    func host() throws -> [HostSample] { try store.hostSamples(since: start) }

    func cpu(of name: String) throws -> [Double?] {
        try store.vmSamples(of: name, from: start, through: clock.now).map(\.cpuPercent)
    }
}

private func waitUntil(_ condition: () throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while try !condition() {
        try #require(ContinuousClock.now < deadline, "timed out")
        try await Task.sleep(for: .milliseconds(2))
    }
}

struct SamplerTests {
    @Test func itReadsMoreOftenWhileAJobVMRuns() async throws {
        let bench = try Bench()
        #expect(try await bench.first() == .seconds(30))
        bench.vm("buildkit", cpuSeconds: 0)
        #expect(await bench.sampler.sample() == .seconds(30))
        bench.clock.advance(by: .seconds(30))

        bench.vm("gha-1", cpuSeconds: 1)
        #expect(await bench.sampler.sample() == .seconds(3))
        bench.clock.advance(by: .seconds(3))
        bench.vm("gha-1", cpuSeconds: 7)
        #expect(await bench.sampler.sample() == .seconds(10))
        bench.clock.advance(by: .seconds(10))
        bench.vm("gha-1", cpuSeconds: 12)
        #expect(await bench.sampler.sample() == .seconds(10))
        #expect(try bench.cpu(of: "gha-1") == [nil, 200, 50])
        #expect(try bench.host().last?.runningVMs == 2)

        bench.containers.end("gha-1")
        bench.clock.advance(by: .seconds(10))
        #expect(await bench.sampler.sample() == .seconds(30))
    }

    @Test func aCounterThatWentBackGivesNoCPU() async throws {
        let bench = try Bench()
        bench.vm("gha-1", cpuSeconds: 50)
        try await bench.first()
        for seconds in [1, 3] {
            bench.clock.advance(by: .seconds(10))
            bench.vm("gha-1", cpuSeconds: seconds)
            _ = await bench.sampler.sample()
        }
        #expect(try bench.cpu(of: "gha-1") == [nil, nil, 20])
    }

    @Test func theCPUOfTheMacIsWhatWentBySinceTheReadingBefore() async throws {
        let bench = try Bench()
        try await bench.first(between: CPUTicks(busy: 25, idle: 75))
        bench.clock.advance(by: .seconds(30))
        bench.mac.change { $0.cpu = CPUTicks(busy: 85, idle: 115) }
        _ = await bench.sampler.sample()

        let host = try bench.host()
        #expect(host.map(\.cpuPercent) == [25, 60])
        #expect(host.allSatisfy { $0.pressure == .warn && $0.freePercent == 42 && $0.swapUsedBytes == 7 })
    }

    @Test func anUnreadableCounterDoesNotStopTheOthers() async throws {
        let bench = try Bench()
        bench.vm("gha-1", cpuSeconds: 0)
        bench.mac.change { $0.cpu = nil }
        #expect(await bench.sampler.sample() == .seconds(3))
        #expect(try bench.host().map(\.cpuPercent) == [nil])

        bench.clock.advance(by: .seconds(3))
        bench.mac.change { $0.memory = nil }
        _ = await bench.sampler.sample()
        #expect(try bench.host().count == 1)
        #expect(try bench.cpu(of: "gha-1").count == 2)
    }

    @Test func whenTheVMsCannotBeReadItKeepsItsPace() async throws {
        let bench = try Bench()
        bench.vm("gha-1", cpuSeconds: 0)
        try await bench.first()
        bench.containers.hooks[.usage] = { throw ContainerError.failed("cli down") }
        bench.clock.advance(by: .seconds(3))
        #expect(await bench.sampler.sample() == .seconds(10))
        #expect(try bench.host().map(\.runningVMs) == [1, 0])
    }

    @Test func theRunLoopWaitsAsLongAsTheRoundSays() async throws {
        let bench = try Bench()
        let run = Task { await bench.sampler.run() }
        try await waitUntil { bench.clock.sleepers == 1 }
        bench.clock.advance(by: .milliseconds(250))
        try await waitUntil { try bench.host().count == 1 && bench.clock.sleepers == 1 }
        bench.clock.advance(by: .seconds(29))
        #expect(bench.clock.sleepers == 1)
        bench.clock.advance(by: .seconds(1))
        try await waitUntil { try bench.host().count == 2 }
        run.cancel()
        await run.value
    }
}

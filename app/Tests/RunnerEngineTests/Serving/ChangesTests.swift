import Foundation
import RunnerWire
import Testing
@testable import EngineFakes
@testable import RunnerEngine

@Suite(.timeLimit(.minutes(1))) struct ChangesTests {
    let rig: ServingRig
    init() throws { rig = try ServingRig() }

    /// Lets the watcher look once, and waits until it is back asleep.
    private func look() async throws {
        try await eventually { rig.clock.sleepers == 1 }
        rig.clock.advance(by: Changes.every)
        try await eventually { rig.clock.sleepers == 1 }
    }

    @Test func publicationsCollapseIntoOneSetForEachListener() async throws {
        let slow = try await rig.changes.listen(), other = try await rig.changes.listen()
        for _ in 0..<1000 { await rig.changes.publish([.samples]) }
        await rig.changes.publish([.jobs])
        var signals = slow.signals.makeAsyncIterator()
        #expect(await signals.next() != nil)
        let taken = await rig.changes.take(slow.id)
        #expect(taken.topics == [.samples, .jobs] && taken.revision == 1001)
        #expect(await rig.changes.take(slow.id).topics.isEmpty)
        #expect(await rig.changes.take(other.id).topics == [.samples, .jobs])
        await rig.changes.leave(slow.id)
        await rig.changes.leave(other.id)
    }

    @Test func thereAreNoMoreThan32Listeners() async throws {
        var ids: [Int] = []
        for _ in 0..<Changes.maxListeners { ids.append(try await rig.changes.listen().id) }
        await #expect(throws: Changes.TooManyListeners.self) { _ = try await rig.changes.listen() }
        await rig.changes.leave(ids[0])
        ids[0] = try await rig.changes.listen().id
        for id in ids { await rig.changes.leave(id) }
    }

    @Test func aListenerThatLeftGetsNothingMore() async throws {
        let listener = try await rig.changes.listen()
        await rig.changes.leave(listener.id)
        var signals = listener.signals.makeAsyncIterator()
        #expect(await signals.next() == nil)
    }

    @Test func thereIsNoTimerWhileNobodyListens() async throws {
        #expect(rig.clock.sleepers == 0)
        let listener = try await rig.changes.listen()
        try await eventually { rig.clock.sleepers == 1 }
        await rig.changes.leave(listener.id)
        try await eventually { rig.clock.sleepers == 0 }
        let again = try await rig.changes.listen()
        try await eventually { rig.clock.sleepers == 1 }
        await rig.changes.leave(again.id)
    }

    @Test func onlyWhatChangedIsPublished() async throws {
        let app = try rig.repo("app")
        try rig.store.addEvent(.setup, "before anybody listens", at: rig.clock.now)
        let listener = try await rig.changes.listen()
        func published() async throws -> Set<Topic> {
            try await look()
            return await rig.changes.take(listener.id).topics
        }
        #expect(try await published() == [])

        let job = try rig.job(app)
        #expect(try await published() == [.jobs])
        try rig.store.finishJob(job.id, at: rig.clock.now, "success")
        #expect(try await published() == [.jobs])
        try rig.store.addSamples(host: nil, vms: [VMSample(at: rig.clock.now, vm: "v", memUsedBytes: 1, memLimitBytes: 2, cpuPercent: nil)])
        #expect(try await published() == [.samples])
        try rig.store.addSamples(
            host: HostSample(at: rig.clock.now, pressure: .normal, freePercent: 1, swapUsedBytes: 0, runningVMs: 0, cpuPercent: nil), vms: [])
        #expect(try await published() == [.samples])
        try rig.store.addEvent(.setup, "x", at: rig.clock.now)
        #expect(try await published() == [.events])

        try await rig.scheduler.pause(until: nil, everything: false)
        #expect(try await published() == [.events, .state])
        await rig.changes.leave(listener.id)
    }

    @Test func nothingIsReadBeforeTwoSecondsArePast() async throws {
        let listener = try await rig.changes.listen()
        try await eventually { rig.clock.sleepers == 1 }
        try rig.store.addEvent(.setup, "x", at: rig.clock.now)
        rig.clock.advance(by: Changes.every - .milliseconds(1))
        #expect(rig.clock.sleepers == 1)
        #expect(await rig.changes.take(listener.id).topics == [])
        await rig.changes.leave(listener.id)
    }

    @Test func theProblemsAreReadEveryTenthLook() async throws {
        let app = try rig.repo("app", token: try rig.token("main"))
        let listener = try await rig.changes.listen()
        let token = try #require(try rig.store.repo(app).tokenID)
        try rig.store.noteCheck(ofToken: token, at: rig.clock.now, .rejected)
        for count in 1..<Changes.looksPerProblemCheck {
            try await look()
            #expect(await rig.changes.take(listener.id).topics == [], "look \(count)")
        }
        try await look()
        #expect(await rig.changes.take(listener.id).topics == [.problems])
        await rig.changes.leave(listener.id)
    }

    @Test func aBuildIsPublished() async throws {
        let listener = try await rig.changes.listen()
        let release = Gate()
        rig.containers.hooks[.build] = { await release.wait() }
        _ = try await rig.images.startBuild(of: try rig.imageID)
        try await eventually { try await rig.images.states().contains(where: \.building) }
        try await look()
        #expect(await rig.changes.take(listener.id).topics.contains(.build))
        release.open()
        try await eventually { try await rig.images.states().allSatisfy { !$0.building } }
        await rig.changes.leave(listener.id)
    }
}

import Foundation
import RunnerWire
import Testing
@testable import EngineFakes
@testable import RunnerEngine

/// The app side of a connection.
private struct App {
    let connection: LineConnection
    private var lines: AsyncThrowingStream<Data, any Error>.Iterator

    init(_ socket: Int32) {
        connection = LineConnection(read: socket, write: dup(socket), limit: 16 << 20)
        lines = connection.lines.makeAsyncIterator()
    }

    /// Nil when the engine hung up.
    mutating func line() async -> Data? { try? await lines.next() }

    mutating func next<Answer: Codable & Sendable>(_ answer: Answer.Type = AnyAnswer.self) async throws -> EngineMessage<Answer> {
        try JSONDecoder.engine.decode(EngineMessage<Answer>.self, from: try #require(await line()))
    }

    mutating func update() async throws -> (changed: [Topic], snapshot: Snapshot) {
        let message = try await next()
        guard case .update(let changed, let snapshot) = message else {
            Issue.record("not an update: \(message)")
            throw CancellationError()
        }
        return (changed, snapshot)
    }

    mutating func refusal() async throws -> (id: Int, sentence: String) {
        let message = try await next()
        guard case .refusal(let id, let sentence, _) = message else {
            Issue.record("not a refusal: \(message)")
            throw CancellationError()
        }
        return (id, sentence)
    }

    mutating func answer<Answer: Codable & Sendable>(_ type: Answer.Type) async throws -> (id: Int, value: Answer) {
        let message = try await next(type)
        guard case .answer(let id, let value) = message else {
            Issue.record("not an answer: \(message)")
            throw CancellationError()
        }
        return (id, value)
    }

    /// The hello and the first update.
    mutating func open() async throws {
        _ = try await next()
        _ = try await update()
    }

    func send(_ id: Int, _ request: EngineRequest) throws {
        connection.send(try JSONEncoder.engine.encode(AppMessage(id: id, request: request)))
    }

    func send(_ line: String) { connection.send(Data(line.utf8)) }

    mutating func expectHangUp() async { while await line() != nil {} }
}

private func pair() -> (engine: Int32, app: Int32) {
    var sockets: [Int32] = [0, 0]
    #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0)
    return (sockets[0], sockets[1])
}

@Suite(.timeLimit(.minutes(1))) struct SessionTests {
    let rig: ServingRig
    let updates: Updates
    init() throws {
        rig = try ServingRig()
        updates = Updates(rig.snapshots)
    }

    private func session(watchOnly: Bool = false) -> Session {
        Session(answers: rig.answers, updates: updates, changes: rig.changes, watchOnly: watchOnly)
    }

    private func connect(_ session: Session) -> (app: App, ended: Task<Void, Never>) {
        let sockets = pair()
        let ended = Task { await session.run(sockets.engine) }
        return (App(sockets.app), ended)
    }

    @Test func anAppGetsHelloThenEverythingThenChanges() async throws {
        var (app, ended) = connect(session())
        let hello = try await app.next()
        guard case .hello(let version) = hello else {
            Issue.record("first line \(hello)")
            return
        }
        #expect(version == engineProtocol)
        #expect(try await app.update().changed == Topic.allCases)
        try rig.job(try rig.repo("app"))
        await rig.changes.publish([.events])
        let update = try await app.update()
        #expect(update.changed == [.events] && update.snapshot.stats.running == 1)
        app.connection.close()
        await ended.value
        #expect(rig.clock.sleepers == 0)
    }

    @Test func appsThatHearOfTheSameChangeGetTheSameLine() async throws {
        var first = connect(session()).app, second = connect(session()).app
        try await first.open()
        try await second.open()
        await rig.changes.publish([.jobs])
        let line = try #require(await first.line())
        rig.clock.advance(by: .milliseconds(1))
        #expect(await second.line() == line)
    }

    @Test func answersCarryTheirIDAndMayOvertakeEachOther() async throws {
        let job = try rig.job(try rig.repo("app", token: try rig.token("main")))
        rig.github.report(JobReport(state: .running, steps: []), for: job.githubID)
        let release = Gate()
        rig.github.hooks[.job] = { await release.wait() }
        var app = connect(session()).app
        try await app.open()
        try app.send(7, .steps(job: job.id))
        try app.send(8, .runSettings)
        let fast = try await app.answer(RunSettings.self)
        #expect(fast.id == 8 && fast.value == RunSettings())
        release.open()
        let slow = try await app.answer(JobSteps.self)
        #expect(slow.id == 7 && slow.value.steps.isEmpty)
    }

    @Test func aRefusalSaysWhy() async throws {
        var app = connect(session()).app
        try await app.open()
        try app.send(3, .job(9999))
        let refusal = try await app.refusal()
        #expect(refusal.id == 3 && refusal.sentence == "This job is no longer in the history.")
    }

    @Test func aRequestThatIsNotKnownIsRefusedAndTheSessionGoesOn() async throws {
        var app = connect(session()).app
        try await app.open()
        app.send(#"{"id":4,"request":{"reboot":{}}}"#)
        let refusal = try await app.refusal()
        #expect(refusal.id == 4 && refusal.sentence == "The runner does not know this request.")
        try app.send(5, .repos)
        #expect(try await app.answer(RepoList.self).id == 5)
    }

    @Test(arguments: ["nope", "", #"{"request":{}}"#, #"{"id":1,"x":""# + String(repeating: "a", count: 300 << 10) + #""}"#])
    func aLineThatCannotBeReadEndsTheSession(line: String) async throws {
        var (app, ended) = connect(session())
        try await app.open()
        app.send(line)
        await app.expectHangUp()
        await ended.value
    }

    @Test func anotherMacOnlyWatchesAndCancels() async throws {
        let job = try rig.job(try rig.repo("app", token: try rig.token("main")), vm: "gha-a")
        rig.github.report(JobReport(state: .running, steps: []), for: job.githubID)
        var app = connect(session(watchOnly: true)).app
        try await app.open()
        let allowed: [EngineRequest] = [
            .jobs(JobQuery()), .job(job.id), .steps(job: job.id), .series(.hour), .events(EventQuery()), .cancel(job: job.id),
        ]
        for (id, request) in allowed.enumerated() {
            try app.send(id, request)
            // An update can come in between, after the cancel.
            var message = try await app.next()
            while case .update = message { message = try await app.next() }
            guard case .answer(id, _) = message else {
            Issue.record("\(request): \(message)")
            return
        }
        }
        for request: EngineRequest in [.tokens, .reachableRepos(1), .unlockTokens, .saveRunSettings(RunSettings(maxVms: 9)), .deleteRepo(job.repoID), .phones] {
            try app.send(99, request)
            var message = try await app.next()
            while case .update = message { message = try await app.next() }
            guard case .refusal(99, let sentence, _) = message else {
            Issue.record("\(request): \(message)")
            return
        }
            #expect(sentence == "Another Mac can only watch and stop jobs. Change this on the runner Mac.")
        }
        #expect(try rig.store.runSettings() == RunSettings() && rig.store.repos().count == 1)
    }

    @Test func aCancelledSessionHangsUp() async throws {
        var (app, ended) = connect(session())
        try await app.open()
        ended.cancel()
        await app.expectHangUp()
        await ended.value
    }

    @Test func aCancelGoesOnWhenTheAppGoes() async throws {
        let job = try rig.job(try rig.repo("app"), vm: "gha-a")
        let reached = Gate(), release = Gate()
        rig.containers.hooks[.kill] = {
            reached.open()
            await release.wait()
            try Task.checkCancellation()
        }
        var (app, ended) = connect(session())
        try await app.open()
        try app.send(1, .cancel(job: job.id))
        await reached.wait()
        app.connection.close()
        release.open()
        await ended.value
        #expect(try rig.store.job(job.id).result == .stopped)
    }

    @Test func anAppOverTheLimitIsTurnedAway() async throws {
        for _ in 0..<Changes.maxListeners { _ = try await rig.changes.listen() }
        var (app, ended) = connect(session())
        #expect(await app.line() == nil)
        await ended.value
    }

    /// Sockets that hold almost nothing, so that an app that does not read is
    /// felt at once.
    private func narrowPair() -> (engine: Int32, app: Int32) {
        let sockets = pair()
        var size: Int32 = 512
        for socket in [sockets.engine, sockets.app] {
            setsockopt(socket, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(socket, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        return sockets
    }

    @Test func anAppThatTakesNothingIsDropped() async throws {
        let sockets = narrowPair()
        var session = session()
        session.writeLimit = .milliseconds(100)
        await session.run(sockets.engine)
        close(sockets.app)
        #expect(rig.clock.sleepers == 0)
    }

    @Test func aSlowAppGetsTheNewestStateAndNoQueueOfOldOnes() async throws {
        let app = try rig.repo("app")
        let sockets = narrowPair()
        let session = session()
        let ended = Task { await session.run(sockets.engine) }
        try await eventually { rig.clock.sleepers == 1 }
        for _ in 0..<50 {
            try rig.job(app)
            await rig.changes.publish([.jobs])
        }
        var reader = App(sockets.app)
        try await reader.open()
        var updates = 0, running = 0
        while running < 50 {
            running = try await reader.update().snapshot.stats.running
            updates += 1
        }
        #expect(updates <= 2)
        reader.connection.close()
        await ended.value
    }

    @Test func theServerListensOnBothSocketsUntilItIsCancelled() async throws {
        let paths = EnginePaths(data: rig.folder)
        let server = Server(paths: paths, answers: rig.answers, snapshots: rig.snapshots)
        let serving = Task { try await server.run() }
        try await eventually { FileManager.default.fileExists(atPath: paths.watchSocket) }
        func app(_ path: String) async throws -> App {
            var socket: Int32 = -1
            try await eventually {
                socket = (try? UnixSocket.connect(to: path)) ?? -1
                return socket >= 0
            }
            var app = App(socket)
            try await app.open()
            return app
        }
        for path in [paths.socket, paths.watchSocket] {
            let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
        }
        var owner = try await app(paths.socket), watcher = try await app(paths.watchSocket)
        try owner.send(1, .repos)
        #expect(try await owner.answer(RepoList.self).id == 1)
        try watcher.send(1, .repos)
        #expect(try await watcher.refusal().id == 1)

        serving.cancel()
        _ = try await serving.value
        await owner.expectHangUp()
        await watcher.expectHangUp()
        #expect(!FileManager.default.fileExists(atPath: paths.socket) && !FileManager.default.fileExists(atPath: paths.watchSocket))
    }
}

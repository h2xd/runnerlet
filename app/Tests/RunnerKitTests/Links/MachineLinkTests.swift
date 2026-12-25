import Foundation
import RunnerWire
import Synchronization
import Testing

@testable import RunnerKit

private func update(_ changed: String) -> String {
    Fixture.update.replacing(#""changed":["jobs","state","samples","events","build","problems"]"#, with: #""changed":[\#(changed)]"#)
}

/// A request on its way. Waiting for it gives up, so that a request that the
/// link forgets fails the test and does not hang it.
@MainActor private final class Asked {
    private var result: Result<String, RequestError>?
    private var question: Task<Void, Never>?

    init(_ link: MachineLink, log id: Int64 = 1) {
        question = Task {
            do throws(RequestError) { result = .success(try await link.ask(.buildLog(id)).text) } catch { result = .failure(error) }
        }
    }

    func cancel() { question?.cancel() }

    var value: Result<String, RequestError> {
        get async throws {
            try await until("an answer") { result != nil }
            return result!
        }
    }
}

private final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
}

@MainActor private func online(_ engine: FakeEngine) async throws -> MachineLink {
    let link = MachineLink(Machine(route: .thisMac), enginePath: engine.path)
    link.start()
    try await until("online") { link.isOnline }
    return link
}

@MainActor @Suite struct MachineLinkTests {
    @Test func comesOnlineAndCountsChangesPerTopic() async throws {
        let engine = FakeEngine(greeting: [])
        defer { engine.stop() }
        let link = MachineLink(Machine(route: .thisMac), enginePath: engine.path)
        defer { link.stop() }
        #expect(link.status == .connecting && link.name == "This Mac")
        link.start()
        link.start()
        try await until("connected") { engine.open == 1 }
        engine.send(FakeEngine.hello())
        #expect(link.status == .connecting, "a hello alone is not online")
        engine.send(Fixture.update)
        try await until("online") { link.isOnline }
        #expect(link.name == "Studio Mac mini")
        #expect(link.changes == Dictionary(uniqueKeysWithValues: Topic.allCases.map { ($0, 1) }))

        engine.send(update(#""jobs""#))
        engine.send(update(#""jobs","samples""#))
        try await until("counted") { link.changes[.jobs] == 3 }
        #expect(link.changes[.samples] == 2 && link.changes[.state] == 1 && link.changes.count == 6)
        #expect(engine.accepted == 1, "a second start makes no second connection")
    }

    @Test func answersAreMatchedByTheirNumber() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        defer { link.stop() }
        let first = Asked(link, log: 1)
        let second = Asked(link, log: 2)
        try await until("asked") { engine.requests.count == 2 }
        func number(_ request: EngineRequest) -> Int { engine.requests.first { $0.request == request }!.id }
        // An answer to a number that nobody asked is dropped.
        engine.answer(999, Done(message: ""))
        engine.answer(number(.buildLog(2)), BuildLog(text: "two", done: true, truncated: false))
        engine.answer(number(.buildLog(1)), BuildLog(text: "one", done: true, truncated: false))
        #expect(try await first.value == .success("one"))
        #expect(try await second.value == .success("two"))
    }

    @Test func aRefusalSaysWhy() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        defer { link.stop() }
        let answer = Asked(link)
        try await until("asked") { engine.requests.count == 1 }
        engine.refuse(engine.requests[0].id, "Change this on the runner Mac.")
        #expect(try await answer.value == .failure(.refused("Change this on the runner Mac.", nil)))
        #expect(link.isOnline)
    }

    /// The log and the tokens of another Mac are not in reach, a page of
    /// GitHub is.
    @Test(arguments: [
        (Machine.Route.thisMac, Remedy.log, Remedy?.some(.log)), (.ssh("mini"), .log, nil), (.ssh("mini"), .tokens, nil),
        (.ssh("mini"), .containers, nil), (.ssh("mini"), .github(path: "o/app"), .github(path: "o/app")),
    ])
    func aRemedyIsOnlyOneThatThisMacCanDo(route: Machine.Route, sent: Remedy, shown: Remedy?) async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = MachineLink(Machine(route: route)) { [path = engine.path] () throws(LinkFailure) in try .socket(at: path) }
        defer { link.stop() }
        link.start()
        try await until("online") { link.isOnline }
        let refused = Asked(link)
        try await until("asked") { engine.requests.count == 1 }
        engine.refuse(engine.requests[0].id, "No.", sent)
        #expect(try await refused.value == .failure(.refused("No.", shown)))

        let done = Task { try await link.ask(.cancel(job: 1)) }
        try await until("asked again") { engine.requests.count == 2 }
        engine.answer(engine.requests[1].id, Done(message: "Yes.", remedy: sent))
        #expect(try await done.value.remedy == shown)
    }

    @Test func aRunnerThatSaysNothingIsLeftAndTriedAgain() async throws {
        let engine = FakeEngine(greeting: [])
        defer { engine.stop() }
        let link = MachineLink(Machine(route: .thisMac), enginePath: engine.path)
        defer { link.stop() }
        link.limits.hello = .milliseconds(80)
        link.start()
        try await until("given up") { link.failure == .engineStopped }
        try await until("tried again") { engine.accepted >= 2 }
    }

    @Test func startingOverLeavesASilentConnectionAtOnce() async throws {
        let engine = FakeEngine(greeting: [])
        defer { engine.stop() }
        let link = MachineLink(Machine(route: .thisMac), enginePath: engine.path)
        defer { link.stop() }
        link.limits.hello = .seconds(600)
        link.start()
        try await until("connected") { engine.accepted == 1 }
        link.startOver()
        #expect(link.isTrying)
        // The first click can come before this side knows its connection.
        try await until("connected again") {
            link.startOver()
            return engine.accepted >= 2
        }
    }

    @Test func anAnswerThatNeverComesEndsTheWaitingButNotTheConnection() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        defer { link.stop() }
        link.limits.answer = .milliseconds(60)
        #expect(try await Asked(link).value == .failure(.noAnswer))
        #expect(link.isOnline)

        // This one waits for a question that macOS asks the user.
        let slow = Task { try await link.ask(.unlockTokens) }
        try await until("asked") { engine.requests.count == 2 }
        try await Task.sleep(for: .milliseconds(150))
        engine.answer(engine.requests[1].id, Done(message: "Allowed."))
        #expect(try await slow.value.message == "Allowed.")
    }

    @Test func whoeverCancelsDoesNotWait() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        defer { link.stop() }
        let question = Asked(link)
        try await until("asked") { engine.requests.count == 1 }
        question.cancel()
        #expect(try await question.value == .failure(.noAnswer) && link.isOnline)
        // The late answer belongs to nobody.
        engine.answer(engine.requests[0].id, Done(message: "Late."))
        let next = Asked(link)
        try await until("asked again") { engine.requests.count == 2 }
        engine.answer(engine.requests[1].id, BuildLog(text: "next", done: true, truncated: false))
        #expect(try await next.value == .success("next"))
    }

    @Test func anAnswerToAnotherQuestionIsRefused() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        defer { link.stop() }
        let answer = Asked(link)
        try await until("asked") { engine.requests.count == 1 }
        engine.answer(engine.requests[0].id, Entry(id: 1))
        #expect(try await answer.value == .failure(.refused("This app does not understand the answer of the runner. They may come from different versions of Runnerlet.", nil)))
        #expect(link.isOnline)
    }

    @Test func hangingUpFailsWhatIsInFlightAndTheLinkComesBack() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        defer { link.stop() }
        let first = Asked(link)
        let second = Asked(link)
        try await until("asked") { engine.requests.count == 2 }
        engine.stop()
        // The runner may have done it before it was gone.
        #expect(try await first.value == .failure(.noAnswer))
        #expect(try await second.value == .failure(.noAnswer))
        #expect(link.failure == .engineStopped)
        #expect(link.snapshot != nil, "the last picture stays")
        #expect(try await Asked(link).value == .failure(.offline))

        engine.start()
        link.retryNow()
        try await until("back") { link.isOnline }
        #expect(engine.accepted == 2 && link.changes[.jobs] == 2)
    }

    /// Without `retryNow`, the first pause on this Mac is one second.
    @Test func triesAgainOnItsOwn() async throws {
        let engine = FakeEngine(started: false)
        defer { engine.stop() }
        let link = MachineLink(Machine(route: .thisMac), enginePath: engine.path)
        defer { link.stop() }
        link.start()
        try await until("no socket") { link.failure == .engineStopped }
        engine.start()
        try await until("online") { link.isOnline }
    }

    @Test func aGoodConnectionStartsThePausesOver() async throws {
        let engine = FakeEngine(started: false)
        defer { engine.stop() }
        let tries = Counter()
        let link = MachineLink(Machine(route: .thisMac)) { [path = engine.path] () throws(LinkFailure) in
            tries.add()
            return try .socket(at: path)
        }
        defer { link.stop() }
        link.start()
        // After five failures the pause is five seconds, the longest one here.
        try await until("five failures") {
            link.retryNow()
            return tries.count >= 5
        }
        engine.start()
        try await until("online") {
            link.retryNow()
            return link.isOnline
        }
        engine.hangUp()
        // The pause is one second again.
        try await until("back soon", within: .seconds(3)) { engine.accepted == 2 }
    }

    @Test func aHangUpFromAnotherMacIsALostConnection() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = MachineLink(Machine(route: .ssh("mini"))) { [path = engine.path] () throws(LinkFailure) in
            try .socket(at: path)
        }
        defer { link.stop() }
        link.start()
        try await until("online") { link.isOnline }
        engine.hangUp()
        try await until("offline") { !link.isOnline }
        #expect(link.failure == .lost(""))
    }

    @Test func anotherProtocolNumber() async throws {
        let engine = FakeEngine(greeting: [FakeEngine.hello(2), Fixture.update])
        defer { engine.stop() }
        let link = MachineLink(Machine(route: .thisMac), enginePath: engine.path)
        defer { link.stop() }
        link.start()
        try await until("refused") { link.failure != nil }
        #expect(link.failure == .otherVersion(theirs: 2))
        #expect(link.snapshot == nil)
        try await until("hung up") { engine.open == 0 }
    }

    @Test func aSocketPathThatIsTooLong() {
        #expect(throws: LinkFailure.engineStopped) { try LineConnection.socket(at: "/tmp/" + String(repeating: "x", count: 120)) }
    }

    @Test func stopClosesTheConnectionForGood() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = try await online(engine)
        let waiting = Asked(link)
        try await until("asked") { engine.requests.count == 1 }
        link.stop()
        try await until("closed") { engine.open == 0 }
        #expect(try await waiting.value == .failure(.noAnswer))
        try await Task.sleep(for: .milliseconds(1300))
        #expect(engine.accepted == 1, "no new try after stop")
    }

    @Test(arguments: [
        (1, 1, 1), (2, 2, 2), (3, 4, 4), (4, 5, 8), (6, 5, 32), (7, 5, 60), (1000, 5, 60),
    ])
    func pausesGrowUpToALimit(failures: Int, here: Int, there: Int) {
        #expect(MachineLink.wait(afterFailures: failures, route: .thisMac) == .seconds(here))
        #expect(MachineLink.wait(afterFailures: failures, route: .ssh("mini")) == .seconds(there))
    }
}

@MainActor @Suite struct FleetTests {
    @Test func followKeepsStopsAndStartsLinks() async throws {
        let engines = [FakeEngine(), FakeEngine(), FakeEngine()]
        defer { for engine in engines { engine.stop() } }
        var paths: [UUID: String] = [:]
        let kept = Machine(route: .ssh("kept")), moved = Machine(route: .ssh("old")), gone = Machine(route: .ssh("gone"))
        (paths[kept.id], paths[moved.id], paths[gone.id]) = (engines[0].path, engines[1].path, engines[2].path)
        let fleet = Fleet { machine in
            MachineLink(machine) { [path = paths[machine.id]!] () throws(LinkFailure) in try .socket(at: path) }
        }
        fleet.follow([kept, moved, gone])
        try await until("all online") { fleet.links.allSatisfy(\.isOnline) }
        let before = fleet.links

        var renamed = kept
        renamed.nickname = "Attic"
        var rerouted = moved
        rerouted.route = .ssh("new")
        let added = Machine(route: .ssh("added"))
        paths[added.id] = engines[2].path
        fleet.follow([rerouted, renamed, added])

        #expect(fleet.links.map(\.id) == [moved.id, kept.id, added.id])
        #expect(fleet[kept.id] === before[0] && before[0].name == "Attic")
        #expect(fleet[moved.id] !== before[1] && fleet[moved.id]?.machine.route == .ssh("new"))
        #expect(fleet[gone.id] == nil)
        try await until("new ones online") { fleet.links.allSatisfy(\.isOnline) }
        try await until("old ones closed") { engines.map(\.open) == [1, 1, 1] }
        #expect(engines.map(\.accepted) == [1, 2, 2])

        fleet.follow([])
        try await until("all closed") { engines.map(\.open) == [0, 0, 0] }
    }
}

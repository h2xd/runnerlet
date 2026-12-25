import Foundation
import Observation
import RunnerWire

/// The live link to one runner. It connects on its own, keeps the newest
/// snapshot and tries again when the connection breaks.
@MainActor @Observable
public final class MachineLink: Identifiable {
    public enum Status: Equatable {
        case connecting
        case online
        case offline(LinkFailure)
    }

    public internal(set) var machine: Machine
    public private(set) var status = Status.connecting
    /// The newest snapshot. It stays while the link is down.
    public private(set) var snapshot: Snapshot?
    /// Counts up when something changed. A page loads its data again then.
    public private(set) var changes: [Topic: Int] = [:]
    /// Whether a try runs that the user asked for.
    public private(set) var isTrying = false

    public nonisolated let id: Machine.ID
    public var isOnline: Bool { status == .online }
    public var failure: LinkFailure? { if case .offline(let failure) = status { failure } else { nil } }
    /// The name the user gave it, else the one from its System Settings.
    public var name: String {
        if !machine.nickname.isEmpty { return machine.nickname }
        return snapshot?.machine.name ?? machine.route.host ?? "This Mac"
    }

    /// How long an engine may take for its first word, and for an answer.
    @ObservationIgnored var limits: (hello: Duration, answer: Duration) = (.seconds(20), .seconds(60))

    @ObservationIgnored private let connect: @Sendable () throws(LinkFailure) -> LineConnection
    @ObservationIgnored private var life: Task<Void, Never>?
    @ObservationIgnored private var pause: Task<Void, any Error>?
    @ObservationIgnored private var connection: LineConnection?
    @ObservationIgnored private var waiting: [Int: CheckedContinuation<Data, any Error>] = [:]
    @ObservationIgnored private var lastRequest = 0

    public init(_ machine: Machine, connect: @escaping @Sendable () throws(LinkFailure) -> LineConnection) {
        id = machine.id
        self.machine = machine
        self.connect = connect
    }

    public convenience init(_ machine: Machine, enginePath: String = EnginePaths.installed.socket) {
        self.init(machine) { () throws(LinkFailure) in
            switch machine.route {
            case .thisMac: try .socket(at: enginePath)
            case .ssh(let host): try .ssh(host: host)
            case .invited(let host): try .ssh(host: host, options: WatchKey(for: machine.id).options())
            }
        }
    }

    public func start() {
        guard life == nil else { return }
        life = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let wait = await self?.liveOnce(&failures) else { return }
                await self?.rest(wait)
            }
        }
    }

    public func stop() {
        life?.cancel()
        life = nil
        pause?.cancel()
        connection?.close()
    }

    /// Tries again now, for example after the Mac woke up.
    public func retryNow() {
        guard !isOnline else { return }
        isTrying = life != nil
        pause?.cancel()
    }

    /// Leaves a connection that says nothing, and tries again.
    public func startOver() {
        if !isOnline { connection?.close() }
        retryNow()
    }

    // MARK: Connecting

    /// Stays until the connection ends and returns the time to the next try.
    private func liveOnce(_ failures: inout Int) async -> Duration? {
        do {
            let opened = try await open(connect)
            connection = opened
            let guardian = Task { [limits, weak self] in
                try await Task.sleep(for: limits.hello)
                if self?.isOnline == false { opened.close() }
            }
            defer { guardian.cancel() }
            for try await line in opened.lines {
                try receive(line)
                failures = 0
            }
            status = .offline(machine.route == .thisMac ? .engineStopped : .lost(""))
        } catch {
            status = .offline(error as? LinkFailure ?? .lost(error.localizedDescription))
        }
        connection?.close()
        connection = nil
        isTrying = false
        for request in waiting.values { request.resume(throwing: RequestError.noAnswer) }
        waiting = [:]
        if Task.isCancelled { return nil }
        failures += 1
        return Self.wait(afterFailures: failures, route: machine.route)
    }

    static func wait(afterFailures n: Int, route: Machine.Route) -> Duration {
        let longest = route == .thisMac ? 5 : 60
        return .seconds(min(longest, 1 << min(n - 1, 6)))
    }

    private func rest(_ time: Duration) async {
        let nap = Task { try await Task.sleep(for: time) }
        pause = nap
        try? await withTaskCancellationHandler { try await nap.value } onCancel: { nap.cancel() }
    }

    // MARK: Receiving

    private func receive(_ line: Data) throws {
        switch try JSONDecoder.engine.decode(EngineMessage<AnyAnswer>.self, from: line) {
        case .hello(let theirs):
            if theirs != engineProtocol { throw LinkFailure.otherVersion(theirs: theirs) }
        case .update(let changed, let newest):
            snapshot = newest
            if status != .online { (status, isTrying) = (.online, false) }
            for topic in changed { changes[topic, default: 0] += 1 }
        case .answer(let id, _):
            waiting.removeValue(forKey: id)?.resume(returning: line)
        case .refusal(let id, let sentence, let remedy):
            waiting.removeValue(forKey: id)?.resume(throwing: RequestError.refused(sentence, remedy.flatMap(reachable)))
        }
    }

    /// The log, the tokens and the container tool of another Mac are not in
    /// reach.
    private func reachable(_ remedy: Remedy) -> Remedy? {
        switch remedy {
        case .github: remedy
        case .log, .containers, .tokens: machine.route == .thisMac ? remedy : nil
        }
    }

    // MARK: Asking

    public func ask<Answer>(_ call: EngineCall<Answer>) async throws(RequestError) -> Answer {
        guard let connection, isOnline else { throw .offline }
        lastRequest += 1
        let id = lastRequest
        do {
            let line = try JSONEncoder.engine.encode(AppMessage(id: id, request: call.request))
            let guardian = call.request.isSlow ? nil : Task { [limits, weak self] in
                try await Task.sleep(for: limits.answer)
                self?.giveUp(id)
            }
            defer { guardian?.cancel() }
            let answer = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    waiting[id] = $0
                    connection.send(line)
                    if Task.isCancelled { giveUp(id) }
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.giveUp(id) }
            }
            var value: Answer = try await Self.read(answer)
            if var done = value as? Done {
                done.remedy = done.remedy.flatMap(reachable)
                value = done as? Answer ?? value
            }
            return value
        } catch let error as RequestError {
            throw error
        } catch {
            throw .refused("This app does not understand the answer of the runner. They may come from different versions of Runnerlet.", nil)
        }
    }

    /// Whoever asked does not wait any longer. The engine may still do it.
    private func giveUp(_ id: Int) { waiting.removeValue(forKey: id)?.resume(throwing: RequestError.noAnswer) }

    @concurrent private nonisolated static func read<Answer: Codable & Sendable>(_ line: Data) async throws -> Answer {
        guard case .answer(_, let answer) = try JSONDecoder.engine.decode(EngineMessage<Answer>.self, from: line) else {
            throw RequestError.noAnswer
        }
        return answer
    }
}

private func open(_ connect: @escaping @Sendable () throws(LinkFailure) -> LineConnection) async throws -> LineConnection {
    try await Task.detached { try connect() }.value
}

public enum RequestError: Error, Equatable, Sendable {
    /// Nothing was sent.
    case offline
    /// It was sent. The connection broke before the answer, or the engine
    /// took too long.
    case noAnswer
    /// The engine's own sentence about what is wrong, and what helps.
    case refused(String, Remedy?)

    /// What to say after a change.
    public var sentence: String {
        switch self {
        case .offline: "The runner does not answer, so nothing changed. Try again when it is back."
        case .noAnswer: "The runner gave no answer. Look whether the change is there before you try again."
        case .refused(let why, _): why
        }
    }

    /// What to say when there is nothing to show.
    public var sentenceForReading: String {
        switch self {
        case .offline, .noAnswer: "The runner gave no answer."
        case .refused(let why, _): why
        }
    }

    public var remedy: Remedy? { if case .refused(_, let remedy) = self { remedy } else { nil } }
}

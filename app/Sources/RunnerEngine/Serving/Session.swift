import Foundation
import RunnerWire

/// The update lines. Apps that hear of the same change get the same bytes,
/// so the snapshot is made and encoded once.
actor Updates {
    private let snapshots: SnapshotMaker
    private var last: (revision: Int, changed: [Topic], line: Task<Data, any Error>)?

    init(_ snapshots: SnapshotMaker) { self.snapshots = snapshots }

    /// A line with every topic, for an app that has just come.
    func first() async throws -> Data { try await Self.line(snapshots, Topic.allCases) }

    func line(changed topics: Set<Topic>, revision: Int) async throws -> Data {
        let changed = Topic.allCases.filter(topics.contains)
        if let last, last.revision == revision, last.changed == changed { return try await last.line.value }
        let line = Task { [snapshots] in try await Self.line(snapshots, changed) }
        last = (revision, changed, line)
        return try await line.value
    }

    private static func line(_ snapshots: SnapshotMaker, _ changed: [Topic]) async throws -> Data {
        try JSONEncoder.engine.encode(EngineMessage<AnyAnswer>.update(changed: changed, snapshot: try await snapshots.snapshot()))
    }
}

/// One connected app.
struct Session: Sendable {
    let answers: Answers
    let updates: Updates
    let changes: Changes
    /// For another Mac, which only watches and cancels jobs.
    let watchOnly: Bool
    /// An app that takes no line for this long is dropped.
    var writeLimit: Duration = .seconds(10)

    /// Takes over the socket and returns when the app is gone, or the task is
    /// cancelled.
    func run(_ socket: Int32) async {
        let connection = LineConnection(read: socket, write: dup(socket), limit: longestRequest)
        defer { connection.close() }
        let listener: Changes.Listener
        do {
            listener = try await changes.listen(asWatcher: watchOnly)
        } catch {
            Log.warning("an app was turned away: too many are connected")
            return
        }
        do {
            let hello = try JSONEncoder.engine.encode(EngineMessage<AnyAnswer>.hello(protocol: engineProtocol))
            if await send(hello, over: connection), await send(try await updates.first(), over: connection) {
                await serve(connection, listener)
            }
        } catch {
            Log.error("send the state: \(error.reason)")
        }
        await changes.leave(listener.id)
    }

    /// Sends the changes and answers the requests, all at the same time, until
    /// one of the two directions ends.
    private func serve(_ connection: LineConnection, _ listener: Changes.Listener) async {
        await withDiscardingTaskGroup { group in
            group.addTask {
                await follow(listener, over: connection)
                connection.close()
            }
            do {
                for try await line in connection.lines {
                    guard let answer = read(line) else { break }
                    group.addTask { _ = await send(await answer(), over: connection) }
                }
            } catch {
                Log.warning("a line of an app: \(error.reason)")
            }
            group.cancelAll()
        }
    }

    /// The next change is taken only after the last line is on its way, so a
    /// slow app gets the newest state and never a queue of old ones.
    private func follow(_ listener: Changes.Listener, over connection: LineConnection) async {
        for await _ in listener.signals {
            let (topics, revision) = await changes.take(listener.id)
            guard !topics.isEmpty else { continue }
            do {
                guard await send(try await updates.line(changed: topics, revision: revision), over: connection) else { return }
            } catch {
                Log.error("send the state: \(error.reason)")
                return
            }
        }
    }

    private struct Numbered: Decodable {
        var id: Int
    }

    /// What makes the line that answers this one. Nil when nothing can, which
    /// ends the session.
    private func read(_ line: Data) -> (@Sendable () async -> Data)? {
        let decoder = JSONDecoder.engine
        guard let message = try? decoder.decode(AppMessage.self, from: line) else {
            guard let id = try? decoder.decode(Numbered.self, from: line).id else { return nil }
            return { refusal(id, Answers.Refusal("The runner does not know this request.")) }
        }
        guard !watchOnly || message.request.isForWatchers else {
            return { refusal(message.id, Answers.Refusal("Another Mac can only watch and stop jobs. Change this on the runner Mac.")) }
        }
        return { await reply(to: message) }
    }

    private func reply(to message: AppMessage) async -> Data {
        do {
            return try encoded(try await answers.answer(message.request), to: message.id)
        } catch let refused as Answers.Refusal {
            return refusal(message.id, refused)
        } catch {
            return refusal(message.id, .unexpected)
        }
    }

    private func encoded<Answer: Codable & Sendable>(_ answer: Answer, to id: Int) throws -> Data {
        try JSONEncoder.engine.encode(EngineMessage.answer(id: id, answer))
    }

    private func refusal(_ id: Int, _ why: Answers.Refusal) -> Data {
        // A number and some texts always encode.
        try! JSONEncoder.engine.encode(EngineMessage<AnyAnswer>.refusal(id: id, sentence: why.sentence, remedy: why.remedy))
    }

    private func send(_ line: Data, over connection: LineConnection) async -> Bool {
        let watchdog = Task { [writeLimit] in
            try await Task.sleep(for: writeLimit)
            connection.close()
        }
        defer { watchdog.cancel() }
        return await connection.deliver(line)
    }
}

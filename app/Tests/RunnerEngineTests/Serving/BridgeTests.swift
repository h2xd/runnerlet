import Foundation
import Synchronization
import Testing

@testable import RunnerEngine
@testable import RunnerWire

/// A pipe whose ends are closed one by one.
private struct Ends {
    let read: Int32
    let write: Int32

    init() {
        var ends: [Int32] = [0, 0]
        precondition(pipe(&ends) == 0)
        (read, write) = (ends[0], ends[1])
    }
}

/// The next bytes of `fd`, empty at the end.
private func next(_ fd: Int32) throws -> Data {
    var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    try #require(poll(&waiting, 1, 5000) == 1, "nothing happened")
    var buffer = [UInt8](repeating: 0, count: 64 << 10)
    let count = read(fd, &buffer, buffer.count)
    return Data(buffer.prefix(max(count, 0)))
}

private func send(_ text: String, to fd: Int32) {
    _ = text.withCString { write(fd, $0, strlen($0)) }
}

private final class Outcome: Sendable {
    let result = Mutex<Result<Void, any Error>?>(nil)
}

/// An engine that listens, a bridge to it on a thread of its own, and both of
/// the other ends.
private final class Line {
    private let ended = DispatchSemaphore(value: 0)
    private let outcome = Outcome()
    let input = Ends()
    let output = Ends()
    let engine: Int32

    init() throws {
        let path = "/tmp/ghr-\(UUID().uuidString.prefix(8))"
        // Not `UnixSocket.listen`, which changes the umask of the other tests.
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        let address = try #require(sockaddr_un(path: path))
        try #require(address.with { bind(listener, $0, $1) } == 0 && listen(listener, 1) == 0)
        defer {
            close(listener)
            unlink(path)
        }
        let (input, output, ended, outcome) = (input.read, output.write, ended, outcome)
        Thread.detachNewThread {
            let result = Swift.Result { try Bridge.run(socket: path, input: input, output: output) }
            outcome.result.withLock { $0 = result }
            close(output)
            ended.signal()
        }
        var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        try #require(poll(&waiting, 1, 5000) == 1)
        engine = accept(listener, nil, nil)
    }

    /// Whether the bridge ended within `wait`.
    func isOver(within wait: DispatchTimeInterval) -> Bool {
        guard ended.wait(timeout: .now() + wait) == .success else { return false }
        ended.signal()
        return true
    }

    func result() throws -> Result<Void, any Error> {
        try #require(isOver(within: .seconds(5)))
        return try #require(outcome.result.withLock { $0 })
    }

    deinit {
        for fd in [input.read, output.read] { close(fd) }
    }
}

@Test func bytesGoBothWaysUntilTheInputEnds() throws {
    let line = try Line()
    send("request\n", to: line.input.write)
    #expect(try next(line.engine) == Data("request\n".utf8))
    send("update\n", to: line.engine)
    #expect(try next(line.output.read) == Data("update\n".utf8))
    close(line.input.write)
    #expect(throws: Never.self) { try line.result().get() }
    #expect(try next(line.engine).isEmpty)
    close(line.engine)
}

@Test func anEngineThatHangsUpIsGone() throws {
    let line = try Line()
    send("last words\n", to: line.engine)
    close(line.engine)
    #expect(try next(line.output.read) == Data("last words\n".utf8))
    #expect(throws: Bridge.EngineGone.self) { try line.result().get() }
    close(line.input.write)
}

@Test func anEngineThatHangsUpWhileARequestIsSentIsGone() throws {
    for _ in 0..<20 {
        let line = try Line()
        send("request\n", to: line.input.write)
        close(line.engine)
        #expect(throws: Bridge.EngineGone.self) { try line.result().get() }
        close(line.input.write)
    }
}

@Test func aReaderThatIsGoneEndsTheBridge() throws {
    let line = try Line()
    let spare = Ends()
    // Points the reading end elsewhere, so nobody reads the output any more.
    dup2(spare.read, line.output.read)
    // A process that another test is just starting holds the old end a moment.
    repeat { send("update\n", to: line.engine) } while !line.isOver(within: .milliseconds(50))
    #expect(throws: Bridge.Failure.self) { try line.result().get() }
    for fd in [line.engine, line.input.write, spare.read, spare.write] { close(fd) }
}

@Test func withoutAnEngineItIsGone() {
    #expect(throws: Bridge.EngineGone.self) { try Bridge.run(socket: "/tmp/ghr-no-such-socket", input: -1, output: -1) }
}

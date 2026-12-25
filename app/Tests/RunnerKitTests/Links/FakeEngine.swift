import Foundation
import Synchronization
import Testing

@testable import RunnerKit
@testable import RunnerWire

/// An engine on a real Unix socket. It greets, records what it is asked and
/// sends what the test tells it to.
final class FakeEngine: Sendable {
    private struct State {
        var listener: Int32 = -1
        var accepted = 0
        var open: [Int32] = []
        var requests: [Data] = []
    }

    /// Short, because macOS takes at most 104 bytes.
    let path = "/tmp/ghr-t-\(UUID().uuidString.prefix(8)).sock"
    private let state = Mutex(State())
    private let greeting: [String]

    init(greeting: [String] = [FakeEngine.hello(), Fixture.update], started: Bool = true) {
        self.greeting = greeting
        if started { start() }
    }

    static func hello(_ version: Int = 1) -> String { #"{"hello":{"protocol":\#(version)}}"# }

    var accepted: Int { state.withLock { $0.accepted } }
    var open: Int { state.withLock { $0.open.count } }
    var requests: [AppMessage] {
        state.withLock { $0.requests }.map { try! JSONDecoder.engine.decode(AppMessage.self, from: $0) }
    }

    func start() {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        precondition(bound == 0 && listen(fd, 8) == 0, "cannot listen on \(path)")
        state.withLock { $0.listener = fd }
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { break }
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                state.withLock {
                    $0.accepted += 1
                    $0.open.append(client)
                }
                for line in greeting { write(client, line) }
                Thread.detachNewThread { [self] in serve(client) }
            }
        }
    }

    private func serve(_ client: Int32) {
        var buffer = LineBuffer(limit: 1 << 20)
        var bytes = [UInt8](repeating: 0, count: 4096)
        while case let count = read(client, &bytes, bytes.count), count > 0 {
            let lines = (try? buffer.append(Data(bytes[..<count]))) ?? []
            state.withLock { $0.requests += lines }
        }
        state.withLock {
            $0.open.removeAll { $0 == client }
            _ = close(client)
        }
    }

    private func write(_ client: Int32, _ line: String) {
        var rest = ArraySlice((line + "\n").utf8)
        while !rest.isEmpty {
            let n = rest.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            rest = rest.dropFirst(n)
        }
    }

    /// Sends a line to every open connection.
    func send(_ line: String) {
        for client in state.withLock({ $0.open }) { write(client, line) }
    }

    func answer(_ id: Int, _ answer: some Codable & Sendable) {
        send(EngineMessage.answer(id: id, answer))
    }

    func refuse(_ id: Int, _ sentence: String, _ remedy: Remedy? = nil) {
        send(EngineMessage<AnyAnswer>.refusal(id: id, sentence: sentence, remedy: remedy))
    }

    private func send(_ message: some Encodable) {
        send(String(decoding: try! JSONEncoder.engine.encode(message), as: UTF8.self))
    }

    /// Hangs up and takes the socket away, like an engine that quits.
    func stop() {
        state.withLock {
            if $0.listener >= 0 {
                shutdown($0.listener, SHUT_RDWR)
                close($0.listener)
                $0.listener = -1
            }
            for client in $0.open { shutdown(client, SHUT_RDWR) }
        }
        unlink(path)
    }

    func hangUp() {
        state.withLock { for client in $0.open { shutdown(client, SHUT_RDWR) } }
    }
}

struct NeverHappened: Error {}

/// Waits until something on another thread or task is so.
@MainActor func until(_ what: Comment, within: Duration = .seconds(20), _ condition: () -> Bool) async throws {
    let end = ContinuousClock.now + within
    while !condition() {
        if ContinuousClock.now > end {
            Issue.record("never happened: \(what)")
            throw NeverHappened()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

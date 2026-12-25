import Foundation
import RunnerWire

/// Joins two open files to the watch socket of the engine. Another Mac runs
/// this through ssh, so the engine never opens a network port. It blocks the
/// thread it is on.
enum Bridge {
    /// No engine listens on the socket, or it stopped.
    struct EngineGone: LocalizedError {
        var errorDescription: String? { "The runner is not running." }
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        fileprivate init(_ what: String) { errorDescription = "\(what): \(String(cString: strerror(errno)))" }
    }

    /// Copies both ways. Returns when `input` ends, because the other Mac hung
    /// up, and throws `EngineGone` when the engine did.
    static func run(socket path: String, input: Int32 = 0, output: Int32 = 1) throws {
        signal(SIGPIPE, SIG_IGN)
        let engine: Int32
        do { engine = try UnixSocket.connect(to: path) } catch { throw EngineGone() }
        defer { close(engine) }

        var buffer = [UInt8](repeating: 0, count: 16 << 10)
        var files = [pollfd(fd: input, events: Int16(POLLIN), revents: 0), pollfd(fd: engine, events: Int16(POLLIN), revents: 0)]
        while true {
            guard poll(&files, 2, -1) >= 0 else {
                if errno == EINTR { continue }
                throw Failure("poll")
            }
            // What the engine said goes out first, so none of it is lost.
            if files[1].revents != 0 {
                guard let count = receive(engine, into: &buffer), count != 0 else { throw EngineGone() }
                if count > 0, !send(buffer, count, to: output) { throw Failure("write") }
            }
            if files[0].revents != 0 {
                guard let count = receive(input, into: &buffer) else { throw Failure("read") }
                if count == 0 {
                    shutdown(engine, SHUT_WR)
                    return
                }
                if count > 0, !send(buffer, count, to: engine) {
                    drain(engine, to: output, &buffer)
                    throw EngineGone()
                }
            }
        }
    }

    /// The bytes read, 0 at the end, -1 when there is nothing yet and nil
    /// when reading failed.
    private static func receive(_ fd: Int32, into buffer: inout [UInt8]) -> Int? {
        let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if count >= 0 { return count }
        return errno == EINTR || errno == EAGAIN ? -1 : nil
    }

    private static func send(_ buffer: [UInt8], _ count: Int, to fd: Int32) -> Bool {
        buffer.withUnsafeBytes { bytes in
            var sent = 0
            while sent < count {
                let written = write(fd, bytes.baseAddress! + sent, count - sent)
                if written >= 0 {
                    sent += written
                } else if errno == EAGAIN {
                    var full = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&full, 1, -1)
                } else if errno != EINTR {
                    return false
                }
            }
            return true
        }
    }

    /// Passes on what the engine wrote before it went.
    private static func drain(_ engine: Int32, to output: Int32, _ buffer: inout [UInt8]) {
        while let count = receive(engine, into: &buffer), count > 0, send(buffer, count, to: output) {}
    }
}

import Foundation
import Synchronization

/// Text lines in both directions over a pair of open files.
///
/// `lines` ends without an error when the other side closes the connection.
/// A line longer than the limit ends it with `LineTooLong`.
public final class LineConnection: Sendable {
    public struct LineTooLong: LocalizedError {
        public var errorDescription: String? { "The answer was too long." }
    }

    public let lines: AsyncThrowingStream<Data, any Error>
    private let input: DispatchIO
    private let output: DispatchIO
    private let queue: DispatchQueue
    private let onClose: @Sendable () -> Void
    /// Writing to a file whose reader is gone ends the program, unless macOS
    /// took the option against it. It does not when the reader is gone already.
    private let canWrite: Bool

    /// Takes over both files and closes them in the end.
    /// - Parameters:
    ///   - limit: How long a line of the other side may be.
    ///   - onEnd: Ends `lines` after the last one. Without it they just end.
    public init(
        read: Int32, write: Int32, limit: Int,
        onEnd: @escaping @Sendable (AsyncThrowingStream<Data, any Error>.Continuation) -> Void = { $0.finish() },
        onClose: @escaping @Sendable () -> Void = {}
    ) {
        canWrite = fcntl(write, F_SETNOSIGPIPE, 1) != -1
        let queue = DispatchQueue(label: "gh-runner.connection")
        let input = DispatchIO(type: .stream, fileDescriptor: read, queue: queue) { _ in Darwin.close(read) }
        let output = DispatchIO(type: .stream, fileDescriptor: write, queue: queue) { _ in Darwin.close(write) }
        input.setLimit(lowWater: 1)
        (self.input, self.output, self.queue, self.onClose) = (input, output, queue, onClose)

        let (lines, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        self.lines = lines
        let buffer = Mutex(LineBuffer(limit: limit))
        input.read(offset: 0, length: .max, queue: queue) { done, bytes, _ in
            if let bytes, !bytes.isEmpty {
                do {
                    for line in try buffer.withLock({ try $0.append(Data(bytes)) }) { continuation.yield(line) }
                } catch {
                    continuation.finish(throwing: error)
                    input.close(flags: .stop)
                }
            }
            if done {
                input.close()
                onEnd(continuation)
            }
        }
        continuation.onTermination = { [weak self] in if case .cancelled = $0 { self?.close() } }
    }

    public func send(_ line: Data) { send(line) { _ in } }

    /// Returns once the line is on its way, so a slow reader slows down the
    /// writer. False means that the connection is gone.
    public func deliver(_ line: Data) async -> Bool {
        await withCheckedContinuation { sent in send(line) { sent.resume(returning: $0) } }
    }

    private func send(_ line: Data, then: @escaping @Sendable (Bool) -> Void) {
        guard canWrite else { return then(false) }
        let bytes = (line + [newline]).withUnsafeBytes { DispatchData(bytes: $0) }
        queue.async { [output, queue] in
            output.write(offset: 0, data: bytes, queue: queue) { done, _, error in if done { then(error == 0) } }
        }
    }

    public func close() {
        queue.async { [input, output, onClose] in
            input.close(flags: .stop)
            output.close(flags: .stop)
            onClose()
        }
    }
}

private let newline = UInt8(ascii: "\n")

/// Splits a byte stream into lines.
struct LineBuffer {
    let limit: Int
    private var rest = Data()

    init(limit: Int) { self.limit = limit }

    mutating func append(_ bytes: Data) throws(LineConnection.LineTooLong) -> [Data] {
        var lines: [Data] = []
        rest.append(bytes)
        while let end = rest.firstIndex(of: newline) {
            lines.append(Data(rest[rest.startIndex..<end]))
            rest = Data(rest[(end + 1)...])
        }
        if rest.count > limit { throw LineConnection.LineTooLong() }
        return lines
    }
}

// MARK: Unix sockets

extension sockaddr_un {
    /// Nil when the path is too long for a socket.
    init?(path: String) {
        self.init()
        sun_family = sa_family_t(AF_UNIX)
        let fits = path.utf8CString.withUnsafeBytes { bytes in
            withUnsafeMutableBytes(of: &sun_path) { field in
                guard bytes.count <= field.count else { return false }
                field.copyMemory(from: bytes)
                return true
            }
        }
        if !fits { return nil }
    }

    func with<T>(_ call: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: self) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}

public struct SocketError: LocalizedError {
    public var errorDescription: String?
    init(_ what: String, _ path: String, _ code: Int32 = errno) { errorDescription = "\(what) \(path): \(String(cString: strerror(code)))" }
}

public enum UnixSocket {
    /// Connects to the socket at `path` and returns the open file.
    public static func connect(to path: String) throws(SocketError) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError("socket", path) }
        guard let address = sockaddr_un(path: path) else {
            close(fd)
            throw SocketError("connect", path, ENAMETOOLONG)
        }
        guard address.with({ Darwin.connect(fd, $0, $1) }) == 0 else {
            let error = SocketError("connect", path)
            close(fd)
            throw error
        }
        return fd
    }

    /// Opens a socket in the place of a file that is still there. Nobody can
    /// connect before the file is closed to others, because the socket does
    /// not listen until then.
    public static func listen(at path: String) throws(SocketError) -> Int32 {
        guard let address = sockaddr_un(path: path) else { throw SocketError("listen", path, ENAMETOOLONG) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError("socket", path) }
        unlink(path)
        guard address.with({ bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
            let error = SocketError("listen", path)
            close(fd)
            throw error
        }
        return fd
    }
}

import Foundation
import RunnerWire

/// The engine's local interface: two Unix sockets that only the owner can
/// open. The one of `watchSocket` is for other Macs.
struct Server: Sendable {
    let paths: EnginePaths
    let answers: Answers
    let snapshots: SnapshotMaker

    private struct Connection: Sendable {
        var socket: Int32
        var watchOnly: Bool
    }

    /// Serves until the task is cancelled. Then it removes the sockets and
    /// ends the sessions.
    func run() async throws {
        let (connections, accepted) = AsyncThrowingStream<Connection, any Error>.makeStream()
        var listeners: [(path: String, source: any DispatchSourceRead)] = []
        defer {
            for listener in listeners {
                listener.source.cancel()
                unlink(listener.path)
            }
        }
        for (path, watchOnly) in [(paths.socket, false), (paths.watchSocket, true)] {
            listeners.append((path, try listen(at: path, watchOnly: watchOnly, into: accepted)))
        }
        let updates = Updates(snapshots)
        try await withThrowingDiscardingTaskGroup { group in
            for try await connection in connections {
                let session = Session(answers: answers, updates: updates, changes: answers.changes, watchOnly: connection.watchOnly)
                group.addTask { await session.run(connection.socket) }
            }
            group.cancelAll()
        }
    }

    /// Accepts without a thread that waits.
    private func listen(
        at path: String, watchOnly: Bool, into accepted: AsyncThrowingStream<Connection, any Error>.Continuation
    ) throws -> any DispatchSourceRead {
        let listener = try UnixSocket.listen(at: path)
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .global())
        source.setEventHandler {
            while true {
                let socket = accept(listener, nil, nil)
                if socket >= 0 {
                    _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
                    accepted.yield(Connection(socket: socket, watchOnly: watchOnly))
                } else if errno != EINTR, errno != ECONNABORTED {
                    // Anything but "nobody waits" would wake this again at once.
                    if errno != EWOULDBLOCK { accepted.finish(throwing: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)) }
                    return
                }
            }
        }
        source.setCancelHandler { close(listener) }
        source.activate()
        return source
    }
}

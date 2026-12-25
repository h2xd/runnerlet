import Foundation
import Synchronization

/// One run of a program. Cancelling the task ends it: first with SIGTERM, and
/// with SIGKILL when it is still there after `grace`. `run` returns only when
/// the program is gone.
struct Command: Sendable {
    var executable: URL
    var arguments: [String]
    /// Added to the environment of the engine.
    var environment: [String: String] = [:]
    var grace: Duration = .seconds(5)

    /// How a program ended and what it wrote.
    struct Result: Sendable {
        var status: Int32
        var signalled: Bool
        var output = Data()
        var errors = Data()

        var succeeded: Bool { status == 0 && !signalled }
        var ending: String { signalled ? "signal: \(status)" : "exit status \(status)" }
    }

    /// Runs the program and keeps all it writes.
    func run() async throws -> Result {
        let written = Mutex((output: Data(), errors: Data()))
        var result = try await run(
            output: { piece in written.withLock { $0.output.append(piece) } },
            errors: { piece in written.withLock { $0.errors.append(piece) } })
        (result.output, result.errors) = written.withLock { $0 }
        return result
    }

    /// Runs the program and hands over what it writes, piece by piece. Without
    /// `errors`, stderr goes to `output` too, in the order it was written.
    func run(output: @escaping @Sendable (Data) -> Void, errors: (@Sendable (Data) -> Void)? = nil) async throws -> Result {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }

        let queue = DispatchQueue(label: "gh-runner.command")
        let done = DispatchGroup()
        let out = Pipe()
        let err = errors == nil ? out : Pipe()
        process.standardOutput = out
        process.standardError = err
        var readers = [Self.read(out, queue: queue, done: done, into: output)]
        if let errors { readers.append(Self.read(err, queue: queue, done: done, into: errors)) }

        let child = Child()
        let (grace, pipes) = (grace, readers)
        done.enter()
        process.terminationHandler = { _ in
            child.gone()
            // A program that this one started may still hold a pipe open.
            queue.asyncAfter(deadline: .now() + grace.seconds) {
                for reader in pipes { reader.cancel() }
            }
            done.leave()
        }
        // Only the child may write, so that the pipes end when it does.
        func closeWritingEnds() {
            try? out.fileHandleForWriting.close()
            if errors != nil { try? err.fileHandleForWriting.close() }
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            done.leave()
            closeWritingEnds()
            for reader in pipes { reader.cancel() }
            throw error
        }
        closeWritingEnds()

        await withTaskCancellationHandler {
            child.started(process.processIdentifier, grace: grace)
            await withCheckedContinuation { finished in
                done.notify(queue: queue) { finished.resume() }
            }
        } onCancel: {
            child.cancel(grace: grace)
        }
        return Result(status: process.terminationStatus, signalled: process.terminationReason == .uncaughtSignal || child.wasSignalled)
    }

    /// Reads until the pipe ends or the source is cancelled. What is in the pipe
    /// by then still arrives.
    private static func read(
        _ pipe: Pipe, queue: DispatchQueue, done: DispatchGroup, into sink: @escaping @Sendable (Data) -> Void
    ) -> any DispatchSourceRead {
        let handle = pipe.fileHandleForReading
        let file = handle.fileDescriptor
        _ = fcntl(file, F_SETFL, O_NONBLOCK)
        // False at the end of the pipe.
        @Sendable func readOnce() -> Bool {
            let memory = UnsafeMutableRawPointer.allocate(byteCount: pipeSize, alignment: 1)
            defer { memory.deallocate() }
            let count = Darwin.read(file, memory, pipeSize)
            if count > 0 { sink(Data(bytes: memory, count: count)) }
            return count > 0 || count < 0 && (errno == EAGAIN || errno == EINTR)
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: file, queue: queue)
        done.enter()
        source.setEventHandler { if !readOnce() { source.cancel() } }
        source.setCancelHandler {
            _ = readOnce()
            try? handle.close()
            done.leave()
        }
        source.activate()
        return source
    }
}

/// The most that a pipe holds.
private let pipeSize = 64 << 10

/// The process id of a child, for as long as it is safe to signal it.
private final class Child: Sendable {
    private struct State {
        var pid: pid_t?
        var over = false
        var cancelled = false
        var signalled = false
    }

    private let state = Mutex(State())

    var wasSignalled: Bool { state.withLock { $0.signalled } }

    func started(_ pid: pid_t, grace: Duration) {
        let cancelled = state.withLock {
            $0.pid = pid
            return $0.cancelled
        }
        if cancelled { cancel(grace: grace) }
    }

    func gone() { state.withLock { $0.over = true } }

    func cancel(grace: Duration) {
        state.withLock { $0.cancelled = true }
        guard send(SIGTERM) else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + grace.seconds) { _ = self.send(SIGKILL) }
    }

    private func send(_ signal: Int32) -> Bool {
        state.withLock {
            guard let pid = $0.pid, !$0.over else { return false }
            $0.signalled = true
            return Darwin.kill(pid, signal) == 0
        }
    }
}

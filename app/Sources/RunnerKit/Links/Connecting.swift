import Foundation
import RunnerWire
import Synchronization

// MARK: On this Mac

extension LineConnection {
    /// Connects to the socket of the engine on this Mac.
    public static func socket(at path: String) throws(LinkFailure) -> LineConnection {
        guard let fd = try? UnixSocket.connect(to: path) else { throw .engineStopped }
        return LineConnection(read: fd, write: dup(fd), limit: longestAnswer)
    }
}

// MARK: On another Mac

extension LineConnection {
    /// Where the app puts a link to its engine, so that ssh finds it no
    /// matter where the app itself is.
    static let remoteEngine = #""$HOME/Library/Application Support/gh-runner/bin/gh-runner" bridge"#

    /// With a `WatchKey`, the other Mac decides what it starts.
    static func sshArguments(host: String, _ options: [String] = []) -> [String] {
        ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
         "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2"]
            + options + ["--", host, remoteEngine]
    }

    /// Starts ssh, which starts the bridge on the other Mac. The bridge only
    /// lets this Mac watch and cancel.
    public static func ssh(host: String, options: [String] = []) throws(LinkFailure) -> LineConnection {
        guard isValidHost(host) else { throw .unknownHost }
        let ssh = Process()
        ssh.executableURL = URL(filePath: "/usr/bin/ssh")
        ssh.arguments = sshArguments(host: host, options)
        let (input, output, errors) = (Pipe(), Pipe(), Pipe())
        (ssh.standardInput, ssh.standardOutput, ssh.standardError) = (input, output, errors)

        let ended = DispatchGroup()
        ended.enter()
        ssh.terminationHandler = { _ in ended.leave() }
        do { try ssh.run() } catch { throw .lost("ssh did not start: \(error.localizedDescription)") }

        let complaint = Mutex(Data())
        let errorReader = errors.fileHandleForReading
        ended.enter()
        errorReader.readabilityHandler = { handle in
            let bytes = handle.availableData
            guard !bytes.isEmpty else {
                handle.readabilityHandler = nil
                ended.leave()
                return
            }
            complaint.withLock { $0 = ($0 + bytes).suffix(4096) }
        }
        let process = UncheckedProcess(process: ssh)
        return LineConnection(
            read: dup(output.fileHandleForReading.fileDescriptor),
            write: dup(input.fileHandleForWriting.fileDescriptor),
            limit: longestAnswer,
            onEnd: { lines in
                ended.notify(queue: .global()) {
                    let words = String(decoding: complaint.withLock { $0 }, as: UTF8.self)
                    lines.finish(throwing: LinkFailure(sshStatus: process.process.terminationStatus, complaint: words))
                }
            },
            onClose: { process.process.terminate() })
    }

    /// A host name, an address or a name from the ssh config, with an
    /// optional user. A leading dash would be an option of ssh.
    public static func isValidHost(_ host: String) -> Bool {
        !host.isEmpty && !host.hasPrefix("-") && !host.contains { $0.isWhitespace || $0.isNewline }
    }
}

/// An answer of the engine is never longer.
private let longestAnswer = 16 << 20

/// `Process` is not marked Sendable. Reading its exit status after the end
/// and terminating it are safe from any thread.
private struct UncheckedProcess: @unchecked Sendable { let process: Process }

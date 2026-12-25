import Foundation

/// What ending a VM needs besides the tool. Tests replace `processes` and
/// `signal`, so they never touch a real process.
struct Killing: Sendable {
    /// Every process as a line "pid command".
    var processes: @Sendable () async throws -> Data = {
        let ps = Command(executable: URL(filePath: "/bin/ps"), arguments: ["-axww", "-o", "pid=,command="], grace: .seconds(1))
        let result = try await ps.run()
        guard result.succeeded else { throw ContainerError.failed("ps: \(result.ending)") }
        return result.output
    }
    /// Sends SIGKILL, and returns 0 or the error number.
    var signal: @Sendable (pid_t) -> Int32 = { Darwin.kill($0, SIGKILL) == 0 ? 0 : errno }
    /// The limit of `container kill`.
    var toolLimit: Duration = .seconds(8)
    /// How long the VM may take to leave the list.
    var goneLimit: Duration = .seconds(5)
    var poll: Duration = .milliseconds(250)
}

extension ContainerCLI {
    /// With a frozen guest `container kill` hangs. When it takes too long,
    /// fails, or returns while the VM is still listed, this kills the host
    /// process of the VM.
    func kill(_ name: String) async throws {
        guard name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil else {
            throw ContainerError.failed("container kill: bad VM name \"\(name)\"")
        }
        let cause: String
        do {
            _ = try await withTimeout(killing.toolLimit) { try await output(["kill", name], grace: .seconds(1), mayBeGone: true) }
            if await isGone(name) { return }
            cause = "container kill returned, but the VM is still listed"
        } catch let error as ContainerError where error == .notFound || error == .notInstalled {
            throw error
        } catch is TimedOut {
            cause = "container kill did not finish in \(killing.toolLimit)"
        } catch {
            cause = error.reason
        }
        try Task.checkCancellation()
        try await killHost(of: name, because: cause)
    }

    private func killHost(of name: String, because cause: String) async throws {
        let listing: Data
        do {
            listing = try await killing.processes()
        } catch {
            throw ContainerError.failed("end VM \(name): \(cause); list host processes: \(error.reason)")
        }
        let pids = Self.hostProcesses(of: name, in: String(decoding: listing, as: UTF8.self))
        if pids.isEmpty {
            if await isGone(name) { throw ContainerError.notFound }
            try Task.checkCancellation()
            throw ContainerError.failed("end VM \(name): \(cause), and no host process has --uuid \(name)")
        }
        for pid in pids {
            let code = killing.signal(pid)
            if code != 0 && code != ESRCH {
                throw ContainerError.failed("end VM \(name): \(cause); SIGKILL to pid \(pid): \(String(cString: strerror(code)))")
            }
        }
        if await isGone(name) { return }
        try Task.checkCancellation()
        throw ContainerError.failed("end VM \(name): \(cause); still listed \(killing.goneLimit) after SIGKILL to pid \(pids)")
    }

    /// Waits until the VM is not listed. A list that fails counts as listed.
    private func isGone(_ name: String) async -> Bool {
        let deadline = ContinuousClock.now + killing.goneLimit
        while true {
            if let vms = try? await withTimeout(.seconds(3), { try await list() }), !vms.contains(where: { $0.name == name }) { return true }
            if ContinuousClock.now >= deadline { return false }
            do { try await Task.sleep(for: killing.poll) } catch { return false }
        }
    }

    /// The pids of the processes that run the VM, shown by `ps` as
    /// ".../container-runtime-linux start --root <dir> --uuid <name>". The
    /// name has to end the line, so one that starts another does not match.
    static func hostProcesses(of name: String, in listing: String) -> [pid_t] {
        listing.split(separator: "\n").compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let pid = pid_t(parts[0]), pid > 1, pid != getpid() else { return nil }
            let command = parts[1].trimmingCharacters(in: .whitespaces)
            guard let program = command.split(separator: " ").first, program.split(separator: "/").last == "container-runtime-linux",
                  command.hasSuffix(" --uuid \(name)")
            else { return nil }
            return pid
        }
    }
}

import Foundation
import Observation
import RunnerWire

/// The engine on this Mac: a launchd agent, so that it keeps running jobs
/// while the app is closed.
///
/// The agent keeps the label of the version before the app. So launchd never
/// runs both, and two engines never fight over the same VMs.
@MainActor @Observable
public final class EngineService {
    public enum State: Equatable, Sendable {
        /// This Mac runs no jobs.
        case absent
        /// The version before the app runs jobs here. Its data can move over.
        case older(OlderInstall)
        case off
        case on
    }

    public struct OlderInstall: Equatable, Sendable {
        public var program: URL
        public var data: URL

        /// Whether tokens lie there as plain files. The older version had no
        /// other place for them.
        public var hasTokenFiles: Bool { Self.hasTokenFiles(in: data) }
        public static func hasTokenFiles(in data: URL) -> Bool { FileManager.default.fileExists(atPath: data.appending(path: "tokens").path) }
    }

    public enum Work: Equatable, Sendable {
        case starting
        /// Running jobs may finish first.
        case stopping
        /// Running jobs may finish first.
        case restarting
        case moving
        /// Running jobs may finish first.
        case clearing
    }

    public struct Problem: LocalizedError, Equatable, Sendable {
        public var sentence: String
        public var errorDescription: String? { sentence }
    }

    public private(set) var state = State.absent
    public private(set) var work: Work?
    public private(set) var problem: Problem?

    @ObservationIgnored private let label: String
    @ObservationIgnored private let agents: URL
    @ObservationIgnored private let data: URL
    @ObservationIgnored private let program: URL
    @ObservationIgnored private let throwAway: (URL) throws -> Void

    /// `program` is the engine inside the app. `throwAway` puts a folder where
    /// the user can still get it back.
    public init(
        program: URL, label: String = "local.gha-controller",
        agents: URL = .libraryDirectory.appending(path: "LaunchAgents", directoryHint: .isDirectory),
        data: URL = EnginePaths.installed.data,
        throwAway: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) {
        (self.program, self.label, self.agents, self.data, self.throwAway) = (program, label, agents, data, throwAway)
    }

    /// For development and for pictures: changes nothing on this Mac.
    public init(showing state: State) {
        (program, label, agents, data) = (URL(filePath: "/dev/null"), "", URL(filePath: "/dev/null"), URL(filePath: "/dev/null"))
        throwAway = { _ in }
        self.state = state
    }

    private var plist: URL { agents.appending(path: "\(label).plist") }
    private var link: URL { data.appending(path: "bin/gh-runner") }
    private var target: String { "gui/\(getuid())/\(label)" }

    /// Whether macOS still takes the engine for a download, and may not start it.
    public var hasMark: Bool { AppPlace.hasMark(program) }

    // MARK: Looking

    /// Looks again. When the engine is back on, whatever went wrong before is
    /// over.
    public func refresh() async {
        let before = state
        await look()
        if state == .on, before != .on { problem = nil }
    }

    private func look() async {
        guard work == nil, !label.isEmpty else { return }
        guard let job = NSDictionary(contentsOf: plist), let arguments = job["ProgramArguments"] as? [String],
              let binary = arguments.first(where: { $0.hasSuffix("/gh-runner") }) else {
            state = .absent
            return
        }
        guard binary == link.path else {
            state = .older(Self.older(binary: binary, arguments: arguments, environment: job["EnvironmentVariables"] as? [String: String]))
            return
        }
        pointLinkHere()
        state = await isLoaded() ? .on : .off
    }

    /// Finds the data folder like the older version did: the flag, then
    /// GHR_DATA, then a fixed place in the home folder.
    static func older(binary: String, arguments: [String], environment: [String: String]?, home: URL = .homeDirectory) -> OlderInstall {
        var named = environment?["GHR_DATA"].flatMap { $0.isEmpty ? nil : $0 }
        for (place, argument) in arguments.enumerated() {
            let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
            guard let name = parts.first, name == "--data-dir" || name == "-data-dir" else { continue }
            if parts.count == 2 { named = parts[1] } else if arguments.indices.contains(place + 1) { named = arguments[place + 1] }
        }
        let data = named.map { URL(filePath: $0, directoryHint: .isDirectory) }
        return OlderInstall(program: URL(filePath: binary), data: data ?? home.appending(path: "projects/gh-runner/data", directoryHint: .isDirectory))
    }

    // MARK: Changing

    /// Starts the engine now and at every login.
    public func turnOn() async {
        await run(.starting) {
            try self.writePlist()
            _ = await self.launchctl("enable", self.target)
            try await self.load()
        }
    }

    /// Stops the engine. Running jobs finish first.
    public func turnOff() async {
        await run(.stopping) {
            _ = await self.launchctl("disable", self.target)
            await self.unload()
        }
    }

    /// Starts the engine of this version of the app. Running jobs finish
    /// first.
    public func restart() async {
        await run(.restarting) {
            await self.unload()
            try self.writePlist()
            try await self.load()
        }
    }

    /// Stops the older version, copies its data and starts the engine of the
    /// app.
    public func moveOver(from older: OlderInstall) async {
        await replace(.moving) { try await self.adopt(older) }
    }

    /// Starts the engine with nothing in it. The tokens are deleted, the rest
    /// that it knew goes to the Trash. The files of an older version stay
    /// where they are.
    public func startFresh() async {
        await replace(.clearing) {
            guard FileManager.default.fileExists(atPath: self.data.path) else { return }
            try await self.forgetTokens(in: self.data)
            try self.throwAway(self.data)
        }
    }

    /// Deletes the tokens that belong to a data folder, from the keychain and
    /// from plain files. No engine may run on the folder.
    public func forgetTokens(in data: URL) async throws {
        let result = await Shell.run(program.path, "forget-tokens", "--data-dir", data.path)
        guard result.status == 0 else { throw Problem(sentence: "The tokens could not be deleted, so nothing else changed. \(result.lastLine)") }
    }

    /// Stops what runs here, prepares the data and starts the engine of the
    /// app. What ran before starts again when the data cannot be prepared.
    private func replace(_ kind: Work, prepareData: @escaping () async throws -> Void) async {
        await run(kind) {
            let (before, ran) = (try? Data(contentsOf: self.plist), await self.isLoaded())
            await self.unload()
            do {
                try await prepareData()
                try self.writePlist()
            } catch {
                try before?.write(to: self.plist)
                if ran { try await self.load() }
                throw error
            }
            _ = await self.launchctl("enable", self.target)
            try await self.load()
        }
    }

    private func adopt(_ older: OlderInstall) async throws {
        let result = await Shell.run(program.path, "adopt", "--from", older.data.path, "--data-dir", data.path)
        guard result.status == 0 else { throw Problem(sentence: "The data could not be copied, so the older version goes on. \(result.lastLine)") }
    }

    private func run(_ kind: Work, _ steps: @escaping () async throws -> Void) async {
        guard work == nil, !label.isEmpty else { return }
        work = kind
        problem = nil
        do { try await steps() } catch { problem = error as? Problem ?? Problem(sentence: error.localizedDescription) }
        work = nil
        await look()
    }

    // MARK: launchd

    private func writePlist() throws {
        let files = FileManager.default
        try files.createDirectory(at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try files.createDirectory(at: agents, withIntermediateDirectories: true)
        pointLinkHere()
        let log = data.appending(path: "gh-runner.log").path
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/caffeinate", "-i", link.path, "serve", "--data-dir", data.path],
            "EnvironmentVariables": ["PATH": "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ThrottleInterval": 30,
            // Login Items in System Settings then names the app, and not caffeinate.
            "AssociatedBundleIdentifiers": ["local.gh-runner"],
            // Six hours, the longest job on GitHub, so that jobs can finish.
            "ExitTimeOut": 21700,
            "StandardOutPath": log,
            "StandardErrorPath": log,
        ]
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist, options: .atomic)
    }

    /// The agent and the ssh logins of other Macs start the engine through
    /// this link, so the app can move or change.
    private func pointLinkHere() {
        let files = FileManager.default
        guard (try? files.destinationOfSymbolicLink(atPath: link.path)) != program.path else { return }
        try? files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.removeItem(at: link)
        try? files.createSymbolicLink(at: link, withDestinationURL: program)
    }

    private func isLoaded() async -> Bool { await launchctl("print", target).status == 0 }

    /// `bootout` returns before the engine is gone.
    private func unload() async {
        _ = await launchctl("bootout", target)
        while await isLoaded() { try? await Task.sleep(for: .seconds(1)) }
    }

    private func load() async throws {
        if await isLoaded() { return }
        var answer = Shell.Result(status: 1, output: "")
        for attempt in 1...5 {
            answer = await launchctl("bootstrap", "gui/\(getuid())", plist.path)
            if answer.status == 0 { return }
            try await Task.sleep(for: .seconds(attempt))
        }
        let advice = "Look whether Runnerlet is off in System Settings, under General, Login Items & Extensions. Then try again."
        throw Problem(sentence: "macOS did not start the runner. \(advice) macOS says: “\(answer.lastLine)”.")
    }

    private func launchctl(_ arguments: String...) async -> Shell.Result {
        await Shell.run("/bin/launchctl", arguments)
    }
}

/// Runs a program and waits for it.
enum Shell {
    struct Result: Sendable {
        var status: Int32
        var output: String
        /// Whether it took too long, or nobody wanted the answer any more.
        var wasEnded = false
        var lastLine: String { output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "" }
    }

    static func run(_ program: String, _ arguments: String...) async -> Result { await run(program, arguments) }

    /// `input` has to be short, because it is written before anybody reads. With a
    /// `limit`, the program ends after it, and also when the task is cancelled.
    @concurrent static func run(_ program: String, _ arguments: [String], input: String? = nil, limit: Duration? = nil) async -> Result {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        let output = Pipe()
        (process.standardOutput, process.standardError, process.standardInput) = (output, output, FileHandle.nullDevice)
        if let input {
            let pipe = Pipe()
            try? pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? pipe.fileHandleForWriting.close()
            process.standardInput = pipe
        }
        do { try process.run() } catch { return Result(status: 127, output: error.localizedDescription) }
        func result() -> Result {
            let bytes = (try? output.fileHandleForReading.readToEnd()) ?? Data()
            process.waitUntilExit()
            return Result(
                status: process.terminationStatus, output: String(decoding: bytes, as: UTF8.self),
                wasEnded: limit != nil && process.terminationReason == .uncaughtSignal)
        }
        guard let limit else { return result() }
        let clock = Task {
            try await Task.sleep(for: limit)
            process.terminate()
        }
        defer { clock.cancel() }
        return await withTaskCancellationHandler { result() } onCancel: { process.terminate() }
    }
}

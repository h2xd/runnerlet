import Foundation
import RunnerWire

/// The program `gh-runner`: the engine, and what other Macs and the app start
/// it for.
public struct Program: Sendable {
    private static let usage = """
        usage: gh-runner <command> [flags]

        commands:
          serve    run jobs until SIGTERM
          bridge   let another Mac watch: connect stdin and stdout to the engine
          welcome  trade the key of an invitation (--guest its id, --keys the file
                   with the keys) for the one on stdin
          adopt    copy the data of an older install (--from its data folder)
          forget-tokens
                   delete the tokens of the data folder, also from the keychain
          version  print the version

        flags:
          --data-dir <folder>  where the engine keeps its things (or GHR_DATA)
        """

    private enum Command {
        case serve(EnginePaths), bridge(EnginePaths), welcome(UUID, GuestBook), adopt(from: EnginePaths, to: EnginePaths), forgetTokens(EnginePaths), version, help
    }

    /// Runs the command and returns the exit status.
    public static func run(_ arguments: [String], environment: [String: String]) async -> Int32 {
        do {
            switch try command(arguments, environment) {
            case .serve(let paths): try await serve(paths)
            case .bridge(let paths): try Bridge.run(socket: paths.watchSocket)
            case .welcome(let id, let book):
                try Guests.welcome(id, into: book, from: .standardInput, at: .now)
                print(guestIsWelcome)
            case .adopt(let old, let new): try await new.adopt(from: old, into: KeychainVault(.login))
            case .forgetTokens(let paths): try await paths.forgetTokens(in: KeychainVault(.login))
            case .version: print(version)
            case .help: print(usage)
            }
            return 0
        } catch {
            try? FileHandle.standardError.write(contentsOf: Data("\(error.reason)\n".utf8))
            return error is Bridge.EngineGone ? engineGoneStatus : 1
        }
    }

    private static func command(_ arguments: [String], _ environment: [String: String]) throws -> Command {
        var flags: [String: String] = [:]
        var rest = arguments.dropFirst()
        while let flag = rest.popFirst() {
            let parts = flag.split(separator: "=", maxSplits: 1).map(String.init)
            guard ["--data-dir", "--from", "--guest", "--keys"].contains(parts[0]) else { throw Invalid("There is no flag \(parts[0]).\n\(usage)") }
            guard let value = parts.count > 1 ? parts[1] : rest.popFirst(), !value.isEmpty else {
                throw Invalid("The flag \(parts[0]) needs a value.")
            }
            flags[parts[0]] = value
        }
        func folder(_ path: String) -> EnginePaths { EnginePaths(data: URL(filePath: path, directoryHint: .isDirectory).absoluteURL) }
        let named = flags["--data-dir"] ?? environment["GHR_DATA"].flatMap { $0.isEmpty ? nil : $0 }
        let paths = named.map(folder) ?? .installed
        switch arguments.first {
        case "serve": return .serve(paths)
        case "bridge": return .bridge(paths)
        case "welcome":
            guard let id = flags["--guest"].flatMap(UUID.init), let keys = flags["--keys"] else {
                throw Invalid("Say who comes and where the keys are: --guest <id> --keys <file>")
            }
            return .welcome(id, GuestBook(file: URL(filePath: keys), paths: paths))
        case "adopt":
            guard let old = flags["--from"] else { throw Invalid("Say where the older runner keeps its data: --from <folder>") }
            return .adopt(from: folder(old), to: paths)
        case "forget-tokens": return .forgetTokens(paths)
        case "version": return .version
        case "help", "-h", "--help": return .help
        case let command?: throw Invalid("There is no command \(command).\n\(usage)")
        case nil: throw Invalid(usage)
        }
    }

    private static func serve(_ paths: EnginePaths) async throws {
        try paths.createFolder()
        let lock = try FolderLock(paths)
        defer { withExtendedLifetime(lock) {} }
        let store = try Store(path: paths.database.path)
        let engine = Engine(
            paths: paths, store: store, vault: KeychainVault(.login), version: version, machine: .this, github: GitHubAPI(),
            containers: ContainerCLI(), mac: KernelCounters(), notifier: WebPush(from: MachineInfo.this.name),
            guests: Guests(book: .ofThisUser(paths), door: SystemRemoteLogin(), name: MachineInfo.this.name))
        Log.keepShort(paths.log)
        Log.info("serving \(paths.data.path), version \(version)")
        let agent = OwnAgent(of: paths)
        let (stops, stop) = AsyncStream<Void>.makeStream()
        let asked = stopSignals()
        let signals = Task { for await _ in asked { stop.yield() } }
        let watch = Task {
            guard let agent else { return }
            await agent.waitUntilAlone()
            guard !Task.isCancelled else { return }
            Log.info("the app is gone, so its runner ends too")
            stop.yield()
        }
        try await engine.run(until: stops)
        watch.cancel()
        // Also when the user logs out right after they moved the app to the Trash.
        if let agent, agent.isAlone { await agent.remove() }
        signals.cancel()
    }

    /// The one of the app that this program is in.
    private static let version: String = {
        let helpers = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        let info = helpers.flatMap { NSDictionary(contentsOf: $0.deletingLastPathComponent().appending(path: "Info.plist")) }
        return info?["CFBundleShortVersionString"] as? String ?? "dev"
    }()
}

extension MachineInfo {
    static var this: MachineInfo {
        let (host, process) = (Host.current(), ProcessInfo.processInfo)
        return MachineInfo(
            name: host.localizedName ?? process.hostName, cores: process.processorCount, memoryBytes: Int64(process.physicalMemory))
    }
}

/// A value for each SIGTERM and SIGINT, which no longer end the program.
func stopSignals() -> AsyncStream<Void> {
    let (stops, continuation) = AsyncStream<Void>.makeStream()
    let sources = [SIGTERM, SIGINT].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { continuation.yield() }
        source.activate()
        return source
    }
    continuation.onTermination = { _ in sources.forEach { $0.cancel() } }
    return stops
}

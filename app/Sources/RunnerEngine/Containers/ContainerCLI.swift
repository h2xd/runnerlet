import Foundation
import RunnerWire

/// Apple's `container` command line tool, as `AppleTool.version` is.
struct ContainerCLI: Containers {
    /// Where to look for the tool. launchd jobs often have a PATH without
    /// /usr/local/bin, which is where the installer puts it.
    static var usualFolders: [String] {
        (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/usr/local/bin"]
    }

    /// The first start from an image takes longest.
    private static let startLimit: Duration = .minutes(5)
    private static let stopLimit: Duration = .minutes(1)

    var folders = ContainerCLI.usualFolders
    /// How long the tool may think about a question. It can hang when its
    /// service does.
    var readLimit: Duration = .seconds(15)
    var killing = Killing()
    var home = URL.homeDirectory

    func startService() async throws {
        try AppleTool.turnOffRosetta(home: home)
        _ = try await output(AppleTool.start, within: AppleTool.startLimit)
    }

    func list() async throws -> [VM] {
        let entries: [ListEntry] = try await read("list", "--format", "json")
        return entries.map { VM(name: $0.id, startedAt: $0.status?.startedDate ?? .distantPast) }
    }

    func usage() async throws -> [VMUsage] {
        let entries: [StatsEntry] = try await read("stats", "--format", "json", "--no-stream")
        return entries.map {
            VMUsage(
                name: $0.id, memUsedBytes: $0.memoryUsageBytes ?? 0, memLimitBytes: $0.memoryLimitBytes ?? 0,
                cpuTime: .microseconds($0.cpuUsageUsec ?? 0))
        }
    }

    func images() async throws -> [BuiltImage] {
        let entries: [ImageEntry] = try await read("image", "list", "--format", "json")
        return entries.map {
            // The tool writes the registry of Docker Hub before every name that has none.
            var tag = Substring($0.configuration.name)
            for prefix in ["docker.io/", "library/"] where tag.hasPrefix(prefix) { tag = tag.dropFirst(prefix.count) }
            return BuiltImage(tag: String(tag), digest: $0.id, createdAt: $0.configuration.creationDate ?? .distantPast)
        }
    }

    /// The JIT config goes through the environment and only its name is on
    /// the command line, so it does not show in `ps`.
    func run(_ spec: VMSpec) async throws {
        _ = try await output(
            [
                "run", "-d", "--rm", "--name", spec.name, "--memory", spec.memory, "--cpus", String(spec.cpus), "--shm-size", "1G",
                "-e", "JIT", spec.image,
            ],
            environment: ["JIT": spec.jitConfig], within: Self.startLimit)
    }

    func stop(_ name: String) async throws { _ = try await output(["stop", name], within: Self.stopLimit, mayBeGone: true) }

    func deleteImage(_ tag: String) async throws { _ = try await output(["image", "delete", tag], within: Self.stopLimit, mayBeGone: true) }

    func stopBuilder() async throws { _ = try await output(["builder", "stop"]) }

    func build(_ spec: BuildSpec, output: @escaping @Sendable (Data) -> Void) async throws {
        let command = try command([
            "build",
            "--build-arg", "BASE_IMAGE=\(spec.baseImage)",
            "--build-arg", "RUNNER_VERSION=\(spec.runnerVersion)",
            "--build-arg", "EXTRA_APT=\(spec.extraPackages.joined(separator: " "))",
            "-t", spec.tag, spec.folder.path,
        ])
        let result = try await command.run(output: output)
        guard !result.succeeded else { return }
        try Task.checkCancellation()
        throw ContainerError.failed("container build \(spec.tag): \(result.ending)")
    }

    private func command(_ arguments: [String], environment: [String: String] = [:], grace: Duration = .seconds(5)) throws -> Command {
        let paths = folders.map { "\($0)/container" }
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { throw ContainerError.notInstalled }
        return Command(executable: URL(filePath: path), arguments: arguments, environment: environment, grace: grace)
    }

    /// Runs the tool and returns its stdout. Only with `mayBeGone`, "not found"
    /// is about what the command ends or deletes.
    func output(
        _ arguments: [String], environment: [String: String] = [:], grace: Duration = .seconds(5), mayBeGone: Bool = false
    ) async throws -> Data {
        let result = try await command(arguments, environment: environment, grace: grace).run()
        guard !result.succeeded else { return result.output }
        try Task.checkCancellation()
        var message = String(decoding: result.errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        message = String(message.prefix { !$0.isNewline })
        if mayBeGone, message.contains("notFound") || message.contains("not found") { throw ContainerError.notFound }
        if message.hasPrefix("Error: ") { message.removeFirst("Error: ".count) }
        throw ContainerError.failed(message.isEmpty ? "container \(arguments[0]): \(result.ending)" : message)
    }

    private func output(
        _ arguments: [String], environment: [String: String] = [:], within limit: Duration, mayBeGone: Bool = false
    ) async throws -> Data {
        do {
            return try await withTimeout(limit) { try await output(arguments, environment: environment, mayBeGone: mayBeGone) }
        } catch is TimedOut {
            throw ContainerError.failed("container \(arguments[0]) gave no answer in \(Int(limit.seconds)) seconds")
        }
    }

    private func read<T: Decodable>(_ arguments: String...) async throws -> T {
        let data = try await output(arguments, within: readLimit)
        do {
            return try JSONDecoder.isoDates.decode(T.self, from: data)
        } catch {
            throw ContainerError.unreadable("container \(arguments[0])")
        }
    }
}

private struct ListEntry: Decodable {
    struct Status: Decodable { var startedDate: Date? }
    var id: String
    var status: Status?
}

private struct StatsEntry: Decodable {
    var id: String
    var memoryUsageBytes: Int64?
    var memoryLimitBytes: Int64?
    var cpuUsageUsec: Int64?
}

private struct ImageEntry: Decodable {
    struct Configuration: Decodable {
        var name: String
        var creationDate: Date?
    }
    var id: String
    var configuration: Configuration
}

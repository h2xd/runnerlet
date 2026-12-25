import Foundation
import Testing

@testable import RunnerKit

/// A corner of this Mac with its own agent in the real launchd. The programs
/// are shell scripts that write down what happens to them.
@MainActor private final class TestAgent {
    /// Always the same few, because launchd remembers every label that was
    /// turned on or off. Never the label of the app.
    private static var freeLabels = ["local.gh-runner-test", "local.gh-runner-test-2", "local.gh-runner-test-3"]
    let label: String
    var target: String { "gui/\(getuid())/\(label)" }

    /// With a space, like the real data folder.
    let root = FileManager.default.temporaryDirectory.appending(path: "gh runner \(UUID().uuidString)", directoryHint: .isDirectory)
    var agents: URL { root.appending(path: "agents", directoryHint: .isDirectory) }
    var data: URL { root.appending(path: "data", directoryHint: .isDirectory) }
    var plist: URL { agents.appending(path: "\(label).plist") }
    var link: URL { data.appending(path: "bin/gh-runner") }
    private var journal: URL { root.appending(path: "journal") }

    private init(label: String) { self.label = label }

    static func use(_ test: (TestAgent) async throws -> Void) async throws {
        while freeLabels.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let agent = TestAgent(label: freeLabels.removeLast())
        defer { freeLabels.append(agent.label) }
        do {
            try await test(agent)
            try await agent.remove()
        } catch {
            try? await agent.remove()
            throw error
        }
    }

    /// The engine of one version of the app, in its own folder.
    func program(_ name: String, adopt: String = "exit 0", forget: String = "exit 0") throws -> URL {
        let program = root.appending(path: "\(name)/bin/gh-runner")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        #!/bin/sh
        note() { echo "\(name) $*" >> '\(journal.path)'; }
        trap 'sleep 0.3; note ended; exit 0' TERM
        note "$@"
        [ "$1" = adopt ] && { \(adopt); }
        [ "$1" = forget-tokens ] && { \(forget); }
        while :; do sleep 1 & wait $!; done
        """.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return program
    }

    var trash: URL { root.appending(path: "trash", directoryHint: .isDirectory) }

    func service(_ program: URL) -> EngineService {
        EngineService(program: program, label: label, agents: agents, data: data) { [trash] in
            try FileManager.default.moveItem(at: $0, to: trash)
        }
    }

    /// Writes the agent of the version before the app, but does not start it.
    func writeOlder(_ program: URL) throws -> EngineService.OlderInstall {
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        let old = root.appending(path: "old/data", directoryHint: .isDirectory)
        let job: [String: Any] = [
            "Label": label, "RunAtLoad": true, "EnvironmentVariables": ["GHR_DATA": old.path],
            "ProgramArguments": ["/usr/bin/caffeinate", "-i", program.path, "serve"],
        ]
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist)
        return .init(program: program, data: old)
    }

    func bootstrap() async throws {
        try #require(await launchctl("bootstrap", "gui/\(getuid())", plist.path).status == 0)
    }

    /// What the programs did so far, in order.
    var events: [String] { ((try? String(contentsOf: journal, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    func launchctl(_ arguments: String...) async -> Shell.Result { await Shell.run("/bin/launchctl", arguments) }

    private func remove() async throws {
        _ = await launchctl("bootout", target)
        _ = await launchctl("enable", target)
        for _ in 1...100 where await launchctl("print", target).status == 0 { try? await Task.sleep(for: .milliseconds(50)) }
        try FileManager.default.removeItem(at: root)
        try #require(await launchctl("print", target).status != 0, "the test agent still runs")
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct EngineServiceTests {
    @Test func turnsOnOffAndOnAgain() async throws {
        try await TestAgent.use { mac in
            let program = try mac.program("app")
            let service = mac.service(program)
            await service.refresh()
            #expect(service.state == .absent)
            #expect(!FileManager.default.fileExists(atPath: mac.data.path), "looking changes nothing")

            await service.turnOn()
            #expect(service.state == .on && service.work == nil && service.problem == nil)
            let serve = "app serve --data-dir \(mac.data.path)"
            try await until("the engine runs") { mac.events == [serve] }
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: mac.link.path) == program.path)
            let job = try #require(NSDictionary(contentsOf: mac.plist))
            #expect(job["Label"] as? String == mac.label)
            #expect((job["ProgramArguments"] as? [String])?.contains(mac.link.path) == true, "the app can move")
            #expect(job["RunAtLoad"] as? Bool == true && job["KeepAlive"] as? Bool == true)

            let stopping = Task { await service.turnOff() }
            try await until("stopping") { service.work == .stopping }
            await service.turnOn()
            #expect(service.work == .stopping, "one thing at a time")
            await stopping.value
            #expect(service.state == .off && service.work == nil && service.problem == nil)
            #expect(mac.events == [serve, "app ended"], "the engine may finish first")
            let turnedOff = await mac.launchctl("print-disabled", "gui/\(getuid())").output
            #expect(turnedOff.contains(#""\#(mac.label)" => disabled"#), "it stays off after a login")

            await service.turnOn()
            #expect(service.state == .on && service.problem == nil)
            try await until("the engine runs again") { mac.events == [serve, "app ended", serve] }
        }
    }

    @Test func anUpdateOfTheAppRunsAfterARestart() async throws {
        try await TestAgent.use { mac in
            let serve = "serve --data-dir \(mac.data.path)"
            await mac.service(try mac.program("first")).turnOn()
            try await until("the first version runs") { mac.events == ["first \(serve)"] }

            let update = mac.service(try mac.program("second"))
            await update.refresh()
            #expect(update.state == .on)
            let restarting = Task { await update.restart() }
            try await until("restarting") { update.work == .restarting }
            await restarting.value
            #expect(update.state == .on && update.work == nil && update.problem == nil)
            try await until("the second version runs") { mac.events.count == 3 }
            #expect(mac.events == ["first \(serve)", "first ended", "second \(serve)"])
        }
    }

    @Test func theOlderVersionMovesOver() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app"))
            let install = try mac.writeOlder(try mac.program("old"))
            await service.refresh()
            #expect(service.state == .older(install), "also while it is stopped")
            try await mac.bootstrap()
            try await until("the older version runs") { mac.events == ["old serve"] }
            await service.refresh()
            #expect(service.state == .older(install))

            await service.moveOver(from: install)
            #expect(service.state == .on && service.work == nil && service.problem == nil)
            try await until("the app runs") { mac.events.count == 4 }
            #expect(mac.events == [
                "old serve", "old ended",
                "app adopt --from \(install.data.path) --data-dir \(mac.data.path)",
                "app serve --data-dir \(mac.data.path)",
            ])
        }
    }

    @Test func anOlderVersionThatWasTurnedOffMovesOver() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app"))
            let install = try mac.writeOlder(try mac.program("old"))
            _ = await mac.launchctl("disable", mac.target)
            await service.moveOver(from: install)
            #expect(service.state == .on && service.problem == nil)
            try await until("the app runs") { mac.events.last == "app serve --data-dir \(mac.data.path)" }
        }
    }

    @Test func theOlderVersionRunsAgainWhenTheCopyFails() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app", adopt: "echo reading; echo the disk is full >&2; exit 1"))
            let install = try mac.writeOlder(try mac.program("old"))
            let before = try Data(contentsOf: mac.plist)
            try await mac.bootstrap()
            try await until("the older version runs") { mac.events == ["old serve"] }

            await service.moveOver(from: install)
            #expect(service.problem?.sentence == "The data could not be copied, so the older version goes on. the disk is full")
            #expect(service.state == .older(install) && service.work == nil)
            #expect(try Data(contentsOf: mac.plist) == before)
            try await until("the older version runs again") { mac.events.count == 4 }
            #expect(mac.events.last == "old serve" && mac.events[2].hasPrefix("app adopt "))
        }
    }

    @Test func startsFreshInsteadOfMovingOver() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app"))
            let install = try mac.writeOlder(try mac.program("old"))
            try FileManager.default.createDirectory(at: install.data, withIntermediateDirectories: true)
            try Data("history".utf8).write(to: install.data.appending(path: "gh-runner.db"))
            try await mac.bootstrap()
            try await until("the older version runs") { mac.events == ["old serve"] }

            await service.startFresh()
            #expect(service.state == .on && service.work == nil && service.problem == nil)
            try await until("the app runs") { mac.events.count == 3 }
            #expect(mac.events == ["old serve", "old ended", "app serve --data-dir \(mac.data.path)"], "nothing is copied")
            #expect(try String(contentsOf: install.data.appending(path: "gh-runner.db"), encoding: .utf8) == "history")
            #expect(!FileManager.default.fileExists(atPath: mac.trash.path), "there was nothing to throw away")
        }
    }

    @Test func startingFreshThrowsAwayWhatWasThere() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app"))
            await service.turnOn()
            try await until("the app runs") { mac.events.count == 1 }
            try Data("history".utf8).write(to: mac.data.appending(path: "gh-runner.db"))

            await service.startFresh()
            #expect(service.state == .on && service.problem == nil)
            try await until("the app runs again") { mac.events.count == 4 }
            #expect(mac.events[1...2] == ["app ended", "app forget-tokens --data-dir \(mac.data.path)"], "running jobs finish first")
            #expect(try String(contentsOf: mac.trash.appending(path: "gh-runner.db"), encoding: .utf8) == "history")
            #expect(!FileManager.default.fileExists(atPath: mac.data.appending(path: "gh-runner.db").path))
            #expect(FileManager.default.fileExists(atPath: mac.link.path), "other Macs still find the engine")
        }
    }

    @Test func everythingStaysWhenTheTokensCannotBeDeleted() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app", forget: "echo The keychain is locked. >&2; exit 1"))
            await service.turnOn()
            try await until("the app runs") { mac.events.count == 1 }
            try Data("history".utf8).write(to: mac.data.appending(path: "gh-runner.db"))

            await service.startFresh()
            #expect(service.problem?.sentence == "The tokens could not be deleted, so nothing else changed. The keychain is locked.")
            #expect(service.state == .on && service.work == nil)
            try await until("the app runs again") { mac.events.count == 4 }
            #expect(try String(contentsOf: mac.data.appending(path: "gh-runner.db"), encoding: .utf8) == "history")
            #expect(!FileManager.default.fileExists(atPath: mac.trash.path))
        }
    }

    @Test func everythingStaysWhenItCannotBeThrownAway() async throws {
        try await TestAgent.use { mac in
            let service = mac.service(try mac.program("app"))
            await service.turnOn()
            try await until("the app runs") { mac.events.count == 1 }
            try FileManager.default.createDirectory(at: mac.trash, withIntermediateDirectories: true)

            await service.startFresh()
            #expect(service.problem != nil && service.state == .on && service.work == nil)
            try await until("the app runs again") { mac.events.count == 4 }
            #expect(FileManager.default.fileExists(atPath: mac.link.path))
        }
    }
}

@MainActor @Suite struct OlderInstallTests {
    private static let binary = "/Users/me/gh-runner/bin/gh-runner"

    private func install(_ options: [String], _ environment: [String: String]?) -> EngineService.OlderInstall {
        EngineService.older(binary: Self.binary, arguments: ["/usr/bin/caffeinate", "-i", Self.binary, "serve"] + options, environment: environment, home: URL(filePath: "/Users/me"))
    }

    @Test(arguments: [
        ([], nil, "/Users/me/projects/gh-runner/data"),
        ([], ["PATH": "/bin"], "/Users/me/projects/gh-runner/data"),
        ([], ["GHR_DATA": "/Volumes/Big Disk/data"], "/Volumes/Big Disk/data"),
        (["--data-dir", "/srv/data"], nil, "/srv/data"),
        (["--data-dir", "/srv/data", "--config-env", "/dev/null"], ["GHR_DATA": "/other"], "/srv/data"),
        (["--data-dir"], ["GHR_DATA": "/other"], "/other"),
        (["--data-dir=/srv/data"], nil, "/srv/data"),
        (["-data-dir", "/srv/data"], nil, "/srv/data"),
        ([], ["GHR_DATA": ""], "/Users/me/projects/gh-runner/data"),
    ] as [([String], [String: String]?, String)])
    func whereItsDataIs(options: [String], environment: [String: String]?, data: String) {
        let install = install(options, environment)
        #expect(install.program.path == Self.binary && install.data.path == data)
    }
}

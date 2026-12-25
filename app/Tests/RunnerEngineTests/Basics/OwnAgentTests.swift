import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

/// A made-up agent in its own folder. The real launchd knows nothing about it.
@Suite(.timeLimit(.minutes(1))) struct OwnAgentTests {
    private let folder = URL.temporaryDirectory.appending(path: "ghr-agent-\(UUID())", directoryHint: .isDirectory)
    private let label = "local.gh-runner-made-up"
    private var paths: EnginePaths { EnginePaths(data: folder.appending(path: "data", directoryHint: .isDirectory)) }
    private var app: URL { folder.appending(path: "App/gh-runner") }
    private var plist: URL { folder.appending(path: "\(label).plist") }

    private func prepare(running program: String? = nil) throws -> OwnAgent? {
        let files = FileManager.default
        for place in [paths.link, app] { try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true) }
        try Data().write(to: app)
        try files.createSymbolicLink(at: paths.link, withDestinationURL: app)
        let job: [String: Any] = ["Label": label, "ProgramArguments": ["/usr/bin/caffeinate", "-i", program ?? paths.link.path, "serve"]]
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist)
        return OwnAgent(of: paths, label: label, agents: folder)
    }

    private func clear() { try? FileManager.default.removeItem(at: folder) }

    @Test func isOnlyTheOneThatStartedThisEngine() throws {
        defer { clear() }
        #expect(try prepare(running: "/somebody/else/bin/gh-runner") == nil)
        for label in [nil, "", "0", "local.another"] { #expect(OwnAgent(of: paths, label: label, agents: folder) == nil) }
    }

    @Test func leavesWhenTheAppIsGoneForGood() async throws {
        defer { clear() }
        let (agent, clock) = (try #require(try prepare()), FakeClock(t0))
        #expect(!agent.isAlone)
        let wait = Task { await agent.waitUntilAlone(clock) }
        func pass(_ minutes: Int) async throws {
            for _ in 0..<minutes {
                try await eventually("it sleeps") { clock.sleepers == 1 }
                clock.advance(by: .minutes(1))
            }
            try await eventually("it looked") { clock.sleepers == 1 }
        }
        try await pass(9)
        // An update takes the old app away, and puts the new one there.
        try FileManager.default.removeItem(at: app)
        #expect(agent.isAlone)
        try await pass(4)
        try Data().write(to: app)
        try await pass(1)
        try FileManager.default.removeItem(at: app)
        try await pass(4)
        clock.advance(by: .minutes(1))
        await wait.value
        #expect(agent.isAlone)
    }

    @Test func takesItselfAway() async throws {
        defer { clear() }
        let agent = try #require(try prepare())
        let (tool, notes) = (folder.appending(path: "launchctl"), folder.appending(path: "notes"))
        try "#!/bin/sh\necho \"$@\" > '\(notes.path)'\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        await agent.remove(launchctl: tool)
        #expect(!FileManager.default.fileExists(atPath: plist.path))
        #expect(try String(contentsOf: notes, encoding: .utf8) == "bootout gui/\(getuid())/\(label)\n")
        #expect(FileManager.default.fileExists(atPath: paths.link.path), "the data stays")
    }
}

@Suite struct LogFileTests {
    @Test func losesItsBeginningWhenItIsTooLong() throws {
        let path = URL.temporaryDirectory.appending(path: "ghr-log-\(UUID())")
        defer { try? FileManager.default.removeItem(at: path) }
        let text = (1...100).map { "line \($0)\n" }.joined()
        try Data(text.utf8).write(to: path)
        // launchd holds the file open like this.
        let held = open(path.path, O_WRONLY | O_APPEND)
        defer { close(held) }
        LogFile(path: path, limit: text.utf8.count, rest: 20).shorten()
        #expect(try String(contentsOf: path, encoding: .utf8) == text)
        LogFile(path: path, limit: text.utf8.count - 1, rest: 20).shorten()
        write(held, "new\n", 4)
        #expect(try String(contentsOf: path, encoding: .utf8) == "line 99\nline 100\nnew\n")
        LogFile(path: path.appending(path: "nowhere"), limit: 0).shorten()
    }
}

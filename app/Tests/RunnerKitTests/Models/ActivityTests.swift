import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

@Suite struct ActivityTests {
    /// A runner that is set up, with nothing to do.
    private func calm() throws -> Snapshot {
        var now = try snapshot()
        (now.running, now.building, now.problems, now.needs) = ([], false, [], nil)
        return now
    }

    private func problem(_ kind: Problem.Kind) -> Problem { Problem(kind, .error, "") }

    @Test func restsOnlyWhenAllIsWell() throws {
        var now = try calm()
        #expect(now.activity == .resting)
        now.problems = [problem(.imageOld), problem(.tokenExpiring), problem(.repoRefused)]
        #expect(now.activity == .resting)
    }

    @Test(arguments: [Problem.Kind.containerDown, .containerMissing, .githubDown, .startFailed])
    func saysWhenNoJobCanStart(kind: Problem.Kind) throws {
        var now = try calm()
        now.problems = [problem(.imageOld), problem(kind)]
        #expect(now.activity == .blocked)
    }

    /// Each line adds something that matters more than all before it.
    @Test func theMostImportantThingWins() throws {
        var now = try calm()
        let busy = try snapshot().running
        now.problems = [problem(.containerDown)]
        #expect(now.activity == .blocked)
        now.needs = .image
        #expect(now.activity == .needs(.image))
        now.pause = Pause(cause: .hours, only: "e2e")
        #expect(now.activity != .paused)
        now.pause = Pause(cause: .button)
        #expect(now.activity == .paused)
        now.building = true
        #expect(now.activity == .building)
        now.running = busy
        #expect(now.activity == .working(jobs: 2))
        now.draining = true
        #expect(now.activity == .stopping(jobs: 2))
        now.running = []
        #expect(now.activity == .stopping(jobs: 0))
    }

    @Test func isNewUntilTheFirstJob() throws {
        #expect(try snapshot(Fixture.updateEmpty).isNew)
        var now = try calm()
        #expect(!now.isNew)
        now.recent = []
        #expect(!now.isNew, "The jobs are older than the short list")
    }

    @Test func readsWhatIsMissing() throws {
        let line = Fixture.updateEmpty.replacing(#""problems":[]"#, with: #"""
            "problems":[{"kind":"container-down","level":"error","text":"a"},{"kind":"from-the-future","level":"warn","text":"b"}],"needs":"switch","label":"mac-mini"
            """#)
        let now = try snapshot(line)
        #expect(now.needs == .switch && now.label == "mac-mini")
        #expect(now.problems.map(\.kind) == [.containerDown, .other])
        let set = try snapshot(Fixture.updateEmpty)
        #expect(set.needs == nil && set.label == nil)
    }
}

@Suite struct ContainerToolTests {
    private func tool(_ script: String) throws -> (program: String, home: URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "container-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (program, notes) = (folder.appending(path: "container"), folder.appending(path: "notes"))
        try "#!/bin/sh\necho \"$@\" > '\(notes.path)'\n\(script)\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return (program.path, folder)
    }

    /// Without the flag it would wait for an answer that nobody can type.
    @Test func startsTheServiceWithoutQuestions() async throws {
        let (program, home) = try tool("exit 0")
        try await ContainerTool.start(program, home: home)
        #expect(try String(contentsOf: home.appending(path: "notes"), encoding: .utf8) == "system start --enable-kernel-install\n")
        #expect(FileManager.default.fileExists(atPath: home.appending(path: ".config/container/config.toml").path), "a build could hang")
    }

    /// The first start gets the Linux kernel, and the connection may be gone.
    @Test func doesNotWaitForever() async throws {
        let (program, home) = try tool("exec sleep 60")
        await #expect(throws: EngineService.Problem(sentence: "Apple’s container service took too long to start. Check your internet connection, and try again.")) {
            try await ContainerTool.start(program, home: home, limit: .milliseconds(300))
        }
        let start = Task { try await ContainerTool.start(program, home: home) }
        try await Task.sleep(for: .milliseconds(100))
        start.cancel()
        await #expect(throws: CancellationError.self) { try await start.value }
    }

    @Test func passesOnWhatWentWrong() async throws {
        let (program, home) = try tool("echo Verifying; echo 'Error: no space left' >&2; exit 1")
        await #expect(throws: EngineService.Problem(sentence: "Apple’s container service did not start. It says: “Error: no space left”.")) {
            try await ContainerTool.start(program, home: home)
        }
        await #expect(throws: EngineService.Problem(sentence: "Apple’s container tool is not installed.")) {
            try await ContainerTool.start(nil, home: home)
        }
    }
}

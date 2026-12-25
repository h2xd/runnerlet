import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

@Suite struct ToDoTests {
    private func now(needs: Snapshot.Need? = nil, _ problems: Problem...) throws -> Snapshot {
        var now = try snapshot(Fixture.updateEmpty)
        (now.needs, now.problems, now.building) = (needs, problems, false)
        return now
    }

    @Test func theUrgentOnesComeFirstTheChoicesLastAndTheRestIsANotice() throws {
        let (old, refused) = (Problem(.tokenOld, .warning, "Old."), Problem(.repoRefused, .error, "Not found."))
        let (stuck, silent) = (Problem(.workerStuck, .warning, "Stuck."), Problem(.githubDown, .error, "Silent."))
        let (wait, offline) = (Problem(.githubWait, .warning, "Wait."), Problem(.offline, .warning, "No internet."))
        let open = Problem(.repoPublic, .warning, "Public.")
        let now = try now(old, open, stuck, wait, refused, silent, offline)
        #expect(now.toDos == [.solve(refused), .solve(old), .solve(stuck), .solve(open)])
        #expect(now.notices == [wait, silent, offline])
    }

    @Test func aProblemThatSaysWhyTakesThePlaceOfTheNeed() throws {
        let rejected = Problem(.tokenRejected, .error, "GitHub refuses it.")
        #expect(try now(needs: .token).toDos == [.setUp(.token)])
        #expect(try now(needs: .token, rejected).toDos == [.solve(rejected)])
        #expect(try now(needs: .repo, rejected).toDos == [.setUp(.repo), .solve(rejected)])
    }

    @Test func aRunnerThatIsSwitchedOffOnPurposeIsNothingToDo() throws {
        #expect(try now(needs: .switch).toDos.isEmpty)
    }

    @Test(arguments: [true, false]) @MainActor
    func theTokenFilesOfTheOlderVersionWaitOnThisMacOnly(isHere: Bool) async throws {
        var settings = AppSettings()
        settings.oldTokens = URL(filePath: "/old/data", directoryHint: .isDirectory)
        let engine = FakeEngine(greeting: [FakeEngine.hello(), Fixture.update])
        defer { engine.stop() }
        let path = engine.path
        let link = MachineLink(Machine(route: isHere ? .thisMac : .ssh("studio"))) { () throws(LinkFailure) in try .socket(at: path) }
        defer { link.stop() }
        #expect(link.toDos(settings).isEmpty, "nothing is known yet")
        link.start()
        try await until("online") { link.isOnline }
        #expect(link.toDos(settings).contains(.deleteOldTokens(in: settings.oldTokens!)) == isHere)
        settings.oldTokens = nil
        #expect(link.toDos(settings) == link.snapshot?.toDos)
    }
}

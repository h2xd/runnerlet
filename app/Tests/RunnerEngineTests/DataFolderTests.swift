import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

/// An install as the version with the web page left it: its last migration has
/// not run, and the tables of the login are there.
private func olderInstall(in folder: TemporaryFolder) throws -> EnginePaths {
    let paths = EnginePaths(data: folder.url)
    let store = try Store(path: paths.database.path)
    let repo = try store.addRepo("octo-org/app")
    _ = try store.addToken(name: "lost", at: t0)
    try store.noteCheck(ofToken: 1, at: t0, .ok, expiresAt: t0 + .days(80))
    try store.save(RunSettings(maxVms: 5, memory: "7g", cpus: 3, pollSeconds: 20))
    try store.addJob(9, of: repo, "success")
    try store.addEvent(.vm, "history", at: t0)
    try store.use { database in
        try database.script("""
            DELETE FROM schema_migrations WHERE version IN (304, 307); CREATE TABLE auth (x TEXT); CREATE TABLE sessions (x TEXT);
            ALTER TABLE tokens DROP COLUMN vault_key; ALTER TABLE tokens DROP COLUMN saved_at;
            """)
        _ = try database.rows("PRAGMA wal_checkpoint(TRUNCATE)") { $0[0] as Int }
    }
    try FileManager.default.createDirectory(at: paths.tokens, withIntermediateDirectories: true)
    try writeToken(" pat-one\n", in: paths)
    try Data("junk".utf8).write(to: paths.tokens.appending(path: ".tmp-123"))
    return paths
}

private func writeToken(_ secret: String, in paths: EnginePaths, mode: Int = 0o600) throws {
    let file = paths.tokens.appending(path: "1")
    try Data(secret.utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: mode, .modificationDate: t0 - .days(100)], ofItemAtPath: file.path)
}

private func count(_ sql: String, in database: URL) throws -> Int {
    try #require(try Database(path: database.path, mustExist: true).row("SELECT count(*) FROM \(sql)") { $0[0] as Int })
}

private func mode(of file: URL) throws -> Int {
    try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
}

private func isThere(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

@Suite struct AdoptTests {
    let oldFolder = try! TemporaryFolder()
    let newFolder = try! TemporaryFolder()
    let old: EnginePaths
    let new: EnginePaths
    let vault = FakeVault()

    init() throws {
        old = try olderInstall(in: oldFolder)
        new = EnginePaths(data: newFolder.url)
    }

    private func checkCopy(in new: EnginePaths) throws {
        #expect(try mode(of: new.database) == 0o600)
        #expect(!isThere(new.tokens))
        #expect(try FileManager.default.contentsOfDirectory(atPath: new.data.path).filter { $0.contains(".new") }.isEmpty)
        let store = try Store(path: new.database.path)
        #expect(try store.repos().map(\.fullName) == ["octo-org/app"])
        #expect(try store.runSettings() == RunSettings(maxVms: 5, memory: "7g", cpus: 3, pollSeconds: 20))
        #expect(try store.finishedJobs(limit: 9).count == 1)
        #expect(try store.events(limit: 9).map(\.text) == ["history"])
        let (lost, main) = (try store.tokens()[0], try store.tokens()[1])
        #expect(lost.name == "lost" && lost.vaultKey == nil)
        #expect(main.savedAt == t0 - .days(100) && main.expiresAt == t0 + .days(80) && main.status == .ok)
        #expect(vault.now.items == [try #require(main.vaultKey): FakeVault.Item(name: "main", secret: "pat-one")])
    }

    @Test func copiesEverythingAndLeavesTheOlderInstallAsItIs() async throws {
        let new = EnginePaths(data: newFolder.url.appending(path: "Application Support/gh-runner", directoryHint: .isDirectory))
        try await new.adopt(from: old, into: vault)
        try checkCopy(in: new)
        #expect(try mode(of: new.data) == 0o700)
        #expect(try count("schema_migrations WHERE version = 304", in: old.database) == 0)
        #expect(try count("sqlite_master WHERE name IN ('auth', 'sessions')", in: old.database) == 2)
        #expect(try String(contentsOf: old.tokens.appending(path: "1"), encoding: .utf8) == " pat-one\n")
    }

    /// The older version takes them away when it ends.
    @Test func worksWithoutTheFilesNextToTheDatabase() async throws {
        for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: old.database.path + end) }
        try await new.adopt(from: old, into: vault)
        try checkCopy(in: new)
    }

    @Test func keepsNoTokensWhenTheDatabaseCannotBeRead() async throws {
        try Data("not a database, but long enough to look like one".utf8).write(to: old.database)
        await #expect(throws: (any Error).self) { try await new.adopt(from: old, into: vault) }
        #expect(!isThere(new.database) && vault.now.items.isEmpty)
    }

    @Test func keepsNoTokensWhenOneCannotBeTaken() async throws {
        for name in ["x", "y"] {
            _ = try Database(path: old.database.path, mustExist: true).insert("INSERT INTO tokens (name, created_at) VALUES (?, 0)", name)
        }
        try writeToken("pat-one", in: old, mode: 0o644)
        await #expect(throws: Invalid.self) { try await new.adopt(from: old, into: vault) }
        try writeToken("pat-one", in: old)
        for id in [3, 4] {
            try FileManager.default.copyItem(at: old.tokens.appending(path: "1"), to: old.tokens.appending(path: "\(id)"))
        }
        vault.change { $0.limit = 2 }
        await #expect(throws: Invalid("The keychain does not take the token “y”: no room.")) { try await new.adopt(from: old, into: vault) }
        #expect(vault.now.items.isEmpty)
        #expect(!isThere(new.database))
        #expect(try FileManager.default.contentsOfDirectory(atPath: new.data.path).filter { $0.contains(".new") }.isEmpty)

        vault.change { $0.limit = nil }
        try await new.adopt(from: old, into: vault)
        #expect(vault.now.items.count == 3)
    }

    @Test func worksAgainAfterATryThatStoppedHalfway() async throws {
        try FileManager.default.createDirectory(at: new.tokens, withIntermediateDirectories: true)
        for leftover in [new.tokens.appending(path: "1").path] + ["", "-wal", "-shm"].map({ new.database.path + ".new\($0)" }) {
            try Data("half".utf8).write(to: URL(filePath: leftover))
        }
        try await new.adopt(from: old, into: vault)
        try checkCopy(in: new)
    }

    @Test func refusesWhileOneOfTheTwoRuns() async throws {
        for running in [old, new] {
            let lock = try FolderLock(running)
            await #expect(throws: Invalid.self) { try await new.adopt(from: old, into: vault) }
            #expect(!isThere(new.database))
            withExtendedLifetime(lock) {}
        }
        try await new.adopt(from: old, into: vault)
    }

    @Test func refusesToReplaceData() async throws {
        try Data("mine".utf8).write(to: new.database)
        await #expect(throws: Invalid.self) { try await new.adopt(from: old, into: vault) }
        #expect(try Data(contentsOf: new.database) == Data("mine".utf8))
        #expect(vault.now.items.isEmpty)
    }

    @Test func refusesAFolderWithoutAnInstall() async throws {
        let nothing = EnginePaths(data: oldFolder.url.appending(path: "nothing", directoryHint: .isDirectory))
        await #expect(throws: Invalid.self) { try await new.adopt(from: nothing, into: vault) }
        #expect(!isThere(nothing.data))
        #expect(!isThere(new.database))
    }
}

@Suite struct ForgetTokensTests {
    let folder = try! TemporaryFolder()
    let paths: EnginePaths
    let vault = FakeVault()

    init() { paths = EnginePaths(data: folder.url) }

    @Test func removesTheItemsOfThisFolderOnly() async throws {
        let store = try Store(path: paths.database.path)
        for name in ["a", "b", "never"] { _ = try store.addToken(name: name, at: t0) }
        for id: Int64 in [1, 2] { try vault.keep("ghp", for: id, in: store) }
        vault.lockItems()
        let other = try vault.add("theirs", name: "of another folder")

        vault.hooks[.remove] = { throw VaultError.failed("no") }
        await #expect(throws: Invalid("Some tokens are still in the keychain: no.")) { try await paths.forgetTokens(in: vault) }
        vault.hooks[.remove] = nil
        try FileManager.default.createDirectory(at: paths.tokens, withIntermediateDirectories: true)
        try writeToken("pat-one", in: paths)
        try await paths.forgetTokens(in: vault)
        #expect(Array(vault.now.items.keys) == [other])
        #expect(!isThere(paths.tokens))
        #expect(try store.tokens().count == 3)
        #expect(vault.now.questions.isEmpty)
        try await paths.forgetTokens(in: vault)
    }

    @Test func hasNothingToDoWithoutData() async throws {
        try await paths.forgetTokens(in: vault)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.data.path).isEmpty)
        let nowhere = EnginePaths(data: folder.url.appending(path: "nowhere", directoryHint: .isDirectory))
        try await nowhere.forgetTokens(in: vault)
        #expect(!isThere(nowhere.data))
    }

    @Test func deletesFilesThatWereLeftWithoutADatabase() async throws {
        try FileManager.default.createDirectory(at: paths.tokens, withIntermediateDirectories: true)
        try writeToken("pat-one", in: paths)
        try await paths.forgetTokens(in: vault)
        #expect(!isThere(paths.tokens) && !isThere(paths.database))
    }

    @Test func leavesTheDatabaseOfAnOlderVersionAsItIs() async throws {
        let old = try olderInstall(in: folder)
        let before = try Data(contentsOf: old.database)
        try await old.forgetTokens(in: vault)
        #expect(!isThere(old.tokens))
        #expect(try Data(contentsOf: old.database) == before)
        #expect(try count("schema_migrations WHERE version = 307", in: old.database) == 0)
        #expect(try count("tokens", in: old.database) == 2)
    }

    @Test func deletesTheFilesAlsoWhenTheDatabaseIsBroken() async throws {
        let old = try olderInstall(in: folder)
        for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: old.database.path + end) }
        try Data("not a database, but long enough to look like one".utf8).write(to: old.database)
        await #expect(throws: Invalid.self) { try await old.forgetTokens(in: vault) }
        #expect(!isThere(old.tokens))
    }

    @Test func refusesWhileTheEngineRuns() async throws {
        try FileManager.default.createDirectory(at: paths.tokens, withIntermediateDirectories: true)
        let lock = try FolderLock(paths)
        await #expect(throws: Invalid.self) { try await paths.forgetTokens(in: vault) }
        #expect(isThere(paths.tokens))
        withExtendedLifetime(lock) {}
    }
}

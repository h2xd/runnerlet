import Foundation
import Testing

@testable import RunnerEngine

/// A keychain in a file of its own. No test may use the one of the user, or
/// bring up a dialog: so none calls `askForSecret` for a secret that macOS
/// keeps back.
private final class TemporaryKeychain {
    let folder = try! TemporaryFolder()
    var path: String { folder.path("test.keychain-db") }
    var vault: KeychainVault { KeychainVault(.file(path)) }

    init() throws { try security("create-keychain", "-p", "pw", path) }
    deinit { _ = try? security("delete-keychain", path) }

    @discardableResult
    func security(_ arguments: String...) throws -> String {
        let (tool, output) = (Process(), Pipe())
        tool.executableURL = URL(filePath: "/usr/bin/security")
        tool.arguments = arguments
        tool.standardOutput = output
        tool.standardError = FileHandle.nullDevice
        tool.standardInput = FileHandle.nullDevice
        try tool.run()
        let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        tool.waitUntilExit()
        try #require(tool.terminationStatus == 0, "security \(arguments[0])")
        return text
    }

    /// An item of another program, like one of another build of the engine.
    func addForeign(_ key: String) throws { try security("add-generic-password", "-s", "Runnerlet", "-a", key, "-w", "theirs", path) }
}

@Suite(.serialized) struct KeychainVaultTests {
    private let keychain: TemporaryKeychain
    private let searchList: String

    init() throws {
        let list = Process.keychains
        keychain = try TemporaryKeychain()
        searchList = list
    }

    private func error(of work: () async throws(VaultError) -> some Sendable) async -> VaultError? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error
        }
    }

    @Test func aSecretComesBackUnderItsKeyUntilItIsRemoved() async throws {
        let vault = keychain.vault
        let (one, two) = (try vault.add("ghp_one", name: "work"), try vault.add("ghp_two", name: "work"))
        #expect(one != two)
        #expect(try vault.secret(one) == "ghp_one" && vault.secret(two) == "ghp_two")
        #expect(try await vault.askForSecret(one) == "ghp_one", "macOS has nothing to ask")

        try await vault.remove(one)
        #expect(await error { () throws(VaultError) in try vault.secret(one) } == .missing)
        #expect(await error { () async throws(VaultError) in try await vault.askForSecret(one) } == .missing)
        #expect(try vault.secret(two) == "ghp_two")
        try await vault.remove(one)
        #expect(Process.keychains == searchList)
    }

    @Test func theUserFindsATokenByItsName() throws {
        let key = try keychain.vault.add("ghp_one", name: "work laptop")
        let item = try keychain.security("find-generic-password", "-a", key, keychain.path)
        for part in ["\"Runnerlet: work laptop\"", "\"svce\"<blob>=\"Runnerlet\"", "\"desc\"<blob>=\"GitHub token\""] {
            #expect(item.contains(part))
        }
        #expect(!item.contains("ghp_one"))
    }

    @Test func anItemOfAnotherProgramIsLockedButCanBeRemoved() async throws {
        let vault = keychain.vault
        try keychain.addForeign("theirs")
        #expect(await error { () throws(VaultError) in try vault.secret("theirs") } == .locked)
        try await vault.remove("theirs")
        #expect(await error { () throws(VaultError) in try vault.secret("theirs") } == .missing)
    }

    @Test func aLockedKeychainKeepsEverythingUntilItIsOpen() async throws {
        let vault = keychain.vault
        let key = try vault.add("ghp_one", name: "work")
        try keychain.security("lock-keychain", keychain.path)
        #expect(await error { () throws(VaultError) in try vault.secret(key) } == .locked)
        #expect(await error { () throws(VaultError) in try vault.add("ghp_two", name: "work") } == .locked)
        try keychain.security("unlock-keychain", "-p", "pw", keychain.path)
        #expect(try vault.secret(key) == "ghp_one")
    }
}

extension Process {
    /// Where macOS looks for passwords.
    fileprivate static var keychains: String {
        let (tool, output) = (Process(), Pipe())
        tool.executableURL = URL(filePath: "/usr/bin/security")
        tool.arguments = ["list-keychains"]
        tool.standardOutput = output
        try? tool.run()
        return String(decoding: (try? output.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
    }
}

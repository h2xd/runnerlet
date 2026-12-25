import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

@Suite(.timeLimit(.minutes(1))) struct SecretsTests {
    let store = try! Store.empty()
    let vault = FakeVault()
    let clock = FakeClock(t0)
    let secrets: Secrets

    init() { secrets = Secrets(store: store, vault: vault, clock: clock) }

    /// A token with a secret.
    private func token(_ name: String = "main", _ secret: String = "ghp_one") throws -> Int64 {
        let id = try store.addToken(name: name, at: t0)
        try vault.keep(secret, for: id, in: store)
        return id
    }

    @Test func theVaultIsAskedOnce() async throws {
        let id = try token()
        for _ in 0..<5 { #expect(try await secrets.secret(of: id) == "ghp_one") }
        #expect(vault.now.reads == 1)
    }

    @Test func aLockedTokenIsTriedAgainAfterAMinute() async throws {
        let id = try token()
        vault.change { $0.failure = .locked }
        for _ in 0..<3 {
            await #expect(throws: VaultError.locked) { try await secrets.secret(of: id) }
            #expect(await secrets.trouble(of: id) == .locked)
            clock.advance(by: .seconds(15))
        }
        vault.change { $0.failure = nil }
        #expect(await secrets.trouble(of: id) == .locked)
        clock.advance(by: .seconds(15))
        #expect(await secrets.trouble(of: id) == nil)
        #expect(try await secrets.secret(of: id) == "ghp_one")
    }

    @Test func aTokenWithoutAnItemIsMissing() async throws {
        let never = try store.addToken(name: "never", at: t0)
        let gone = try token("gone")
        vault.change { $0.items = [:] }
        for id in [never, gone] {
            await #expect(throws: VaultError.missing) { try await secrets.secret(of: id) }
            #expect(await secrets.trouble(of: id) == .missing)
        }
        try await secrets.save("ghp_new", for: gone)
        #expect(try await secrets.secret(of: gone) == "ghp_new")
    }

    @Test func aNewSecretIsANewItemAndForgetsWhatGitHubSaid() async throws {
        let id = try token()
        let before = try store.token(id)
        try store.noteCheck(ofToken: id, at: t0, .rejected, expiresAt: t0 + .days(1))
        clock.advance(by: .days(100))
        try await secrets.save("ghp_two", for: id)

        let after = try store.token(id)
        let key = try #require(after.vaultKey)
        #expect(key != before.vaultKey && vault.now.items[key]?.name == "main")
        #expect(after.savedAt == t0 + .days(100) && after.status == .unchecked && after.expiresAt == nil && after.checkedAt == nil)
        #expect(vault.secrets == ["ghp_two"])
        #expect(try await secrets.secret(of: id) == "ghp_two")
        #expect(vault.now.reads == 0, "it is known already")
    }

    @Test func anOldItemThatStaysIsNoFailure() async throws {
        let id = try token()
        vault.hooks[.remove] = { throw VaultError.failed("no") }
        try await secrets.save("ghp_two", for: id)
        #expect(try await secrets.secret(of: id) == "ghp_two")
    }

    @Test func aSecretThatIsNotSavedChangesNothing() async throws {
        let id = try token()
        vault.change { $0.failure = .locked }
        await #expect(throws: VaultError.locked) { try await secrets.save("ghp_two", for: id) }
        vault.change { $0.failure = nil }
        #expect(try await secrets.secret(of: id) == "ghp_one")

        try store.use { try $0.script("CREATE TRIGGER full BEFORE UPDATE ON tokens BEGIN SELECT raise(ABORT, 'disk full'); END") }
        await #expect(throws: SQLiteError.self) { try await secrets.save("ghp_two", for: id) }
        #expect(vault.secrets == ["ghp_one"])
    }

    @Test func aDeletedTokenLeavesNoItem() async throws {
        let id = try token()
        _ = try await secrets.secret(of: id)
        try await secrets.delete(id)
        #expect(vault.now.items.isEmpty)
        #expect(try store.tokens().isEmpty)
    }

    @Test func afterAnUpdateTheUserIsAskedOnceForEachToken() async throws {
        let (one, two) = (try token("a", "ghp_a"), try token("b", "ghp_b"))
        vault.lockItems()
        let own = try token("c", "ghp_c")
        for id in [one, two] { #expect(await secrets.trouble(of: id) == .locked) }

        clock.advance(by: .days(9))
        try await secrets.unlock()
        #expect(vault.now.questions == ["a", "b"])
        #expect(try await secrets.secret(of: one) == "ghp_a")
        #expect(try await secrets.secret(of: two) == "ghp_b")
        #expect(vault.secrets == ["ghp_a", "ghp_b", "ghp_c"])
        #expect(vault.now.items.values.allSatisfy { !$0.isLocked }, "the items are of this build now")
        #expect(try store.tokens().allSatisfy { $0.savedAt == t0 }, "the secrets are the same")

        let restarted = Secrets(store: store, vault: vault, clock: clock)
        for id in [one, two, own] { #expect(await restarted.trouble(of: id) == nil) }
        try await secrets.unlock()
        #expect(vault.now.questions.count == 2)
    }

    @Test func theFirstNoEndsTheQuestions() async throws {
        let (one, two) = (try token("a"), try token("b"))
        vault.lockItems()
        vault.hooks[.ask] = { throw VaultError.locked }
        await #expect(throws: VaultError.locked) { try await secrets.unlock() }
        #expect(vault.now.questions == ["a"])
        for id in [one, two] { #expect(await secrets.trouble(of: id) == .locked) }
        #expect(vault.now.items.count == 2)
    }

    @Test func whileMacOSAsksTheRestGoesOn() async throws {
        let (known, locked) = (try token("known", "ghp_known"), try token("locked", "ghp_locked"))
        _ = try await secrets.secret(of: known)
        vault.lockItems()
        let (asked, answer) = (Gate(), Gate())
        vault.hooks[.ask] = {
            asked.open()
            await answer.wait()
        }
        let unlock = Task { try await secrets.unlock() }
        await asked.wait()

        #expect(try await secrets.secret(of: known) == "ghp_known")
        #expect(await secrets.trouble(of: locked) == .locked)
        clock.advance(by: .hours(1))
        #expect(await secrets.trouble(of: locked) == .locked)
        await #expect(throws: VaultError.busy) { try await secrets.unlock() }
        await #expect(throws: VaultError.busy) { try await secrets.save("x", for: known) }
        await #expect(throws: VaultError.busy) { try await secrets.delete(known) }
        #expect(vault.now.questions == ["locked"])

        answer.open()
        try await unlock.value
        #expect(try await secrets.secret(of: locked) == "ghp_locked")
        #expect(await secrets.trouble(of: locked) == nil)
    }
}

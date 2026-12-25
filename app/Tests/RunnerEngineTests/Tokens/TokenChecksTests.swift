import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

@Suite(.timeLimit(.minutes(1))) struct TokenChecksTests {
    let store = try! Store.empty()
    let vault = FakeVault()
    let github = FakeGitHub()
    let clock = FakeClock(t0)
    let secrets: Secrets
    let checks: TokenChecks
    let token: Int64

    init() throws {
        secrets = Secrets(store: store, vault: vault, clock: clock)
        checks = TokenChecks(store: store, secrets: secrets, github: github, clock: clock)
        token = try store.addToken(name: "main", at: t0)
        try vault.keep("ghp_good", for: token, in: store)
    }

    private var status: Token.Status { get throws { try store.token(token).status } }

    @Test func aCheckSavesWhatGitHubSays() async throws {
        try store.addRepo("o/app")
        github.change { $0.expiry = t0 + .days(30) }
        clock.advance(by: .hours(1))
        #expect(try await checks.check(token) == t0 + .days(30))
        let row = try store.token(token)
        #expect(row.expiresAt == t0 + .days(30) && row.status == .ok && row.checkedAt == t0 + .hours(1))

        github.hooks[.access(to: "o/app")] = { throw GitHubError.tokenRefused }
        await #expect(throws: GitHubError.tokenRefused) { try await checks.check(token) }
        #expect(try status == .rejected)
        #expect(await checks.lack(of: token) == nil)

        github.hooks[.access(to: "o/app")] = { throw GitHubError.unreachable("no network") }
        await #expect(throws: GitHubError.unreachable("no network")) { try await checks.check(token) }
        #expect(try status == .rejected, "without an answer, nothing new is known")
    }

    @Test func aTokenThatPassedShowsThatItsCheckFailed() async throws {
        try store.addRepo("o/app")
        _ = try await checks.check(token)
        github.hooks[.access(to: "o/app")] = { throw GitHubError.offline }
        await #expect(throws: GitHubError.offline) { try await checks.check(token) }
        #expect(try status == .error)
    }

    @Test(arguments: [GitHubError.offline, .refused(status: 503, message: "Service Unavailable"), .rateLimited(wait: .minutes(1))])
    func aMissingPermissionIsNotForgottenWithoutAnAnswer(_ silence: GitHubError) async throws {
        try store.addRepo("o/app")
        github.change { $0.lacking = ["o/app": .actions] }
        let lack = Lack(permission: .actions, repo: "o/app")
        await #expect(throws: GitHubError.lacks(lack)) { try await checks.check(token) }
        github.hooks[.access(to: "o/app")] = { throw silence }
        await #expect(throws: silence) { try await checks.check(token) }
        #expect(try status == .rejected)
        #expect(await checks.lack(of: token) == lack)
    }

    @Test func aTokenWithoutARepositoryOnlyHasToBeKnown() async throws {
        github.change { $0.expiry = t0 + .days(30) }
        #expect(try await checks.check(token) == t0 + .days(30))
        #expect(try status == .ok)
        github.hooks[.expiry] = { throw GitHubError.tokenRefused }
        await #expect(throws: GitHubError.tokenRefused) { try await checks.check(token) }
        #expect(try status == .rejected)
    }

    @Test func aCheckCoversEveryRepositoryThatIsOn() async throws {
        for name in ["o/a", "o/b", "o/c"] { try store.addRepo(name) }
        try store.addRepo("o/off", enabled: false)
        github.change { state in
            state.expiry = t0 + .days(30)
            state.publicRepos = ["o/c", "o/off"]
            state.lacking = ["o/b": .actions, "o/off": .administration]
        }
        github.hooks[.access(to: "o/a")] = { throw GitHubError.noRepo("o/a") }
        let lack = Lack(permission: .actions, repo: "o/b")
        await #expect(throws: GitHubError.lacks(lack)) { try await checks.check(token) }
        #expect(try status == .rejected)
        #expect(await checks.lack(of: token) == lack)
        #expect(await checks.audiences == ["o/b": .members, "o/c": .anyone])
        #expect(try store.token(token).expiresAt == t0 + .days(30), "GitHub said it all the same")

        github.change { ($0.lacking, $0.publicRepos) = ([:], []) }
        await #expect(throws: GitHubError.noRepo("o/a")) { try await checks.check(token) }
        #expect(try status == .error)
        #expect(await checks.lack(of: token) == nil)
        #expect(await checks.audiences == ["o/b": .members, "o/c": .members])
    }

    /// The user may change it on GitHub, and the warning should go away soon.
    @Test func aPublicRepositoryIsLookedAtAgainUntilTheUserDecided() async throws {
        try store.addRepo("o/shop")
        github.change { $0.publicRepos = ["o/shop"] }
        await checks.checkDue()
        github.change { $0.approvedRepos = ["o/shop"] }
        await checks.checkDue()
        #expect(await checks.audiences == ["o/shop": .approved])
        github.change { $0.approvedRepos = [] }
        await checks.checkDue()
        #expect(await checks.audiences == ["o/shop": .approved], "that is asked once an hour")
    }

    @Test func theAppLetsGitHubAskFirst() async throws {
        try store.addRepo("o/shop")
        github.change { $0.publicRepos = ["o/shop"] }
        await checks.checkDue()
        let repo = try #require(try store.repos().first)
        github.hooks[.requireApproval] = { throw GitHubError.tokenRefused }
        await #expect(throws: GitHubError.tokenRefused) { try await checks.requireApproval(in: repo, token: token) }
        #expect(await checks.audiences == ["o/shop": .anyone])
        github.hooks[.requireApproval] = nil
        try await checks.requireApproval(in: repo, token: token)
        #expect(await checks.audiences == ["o/shop": .approved] && github.now.approvedRepos == ["o/shop"])
    }

    @Test func aTokenThatCannotBeReadIsNotRefused() async throws {
        try store.addRepo("o/app")
        vault.change { $0.failure = .locked }
        await #expect(throws: VaultError.locked) { try await checks.check(token) }
        #expect(try store.token(token).checkedAt == nil && status == .unchecked)
    }

    @Test func theAnswerAboutAReplacedTokenDoesNotCount() async throws {
        try store.addRepo("o/app")
        clock.advance(by: .seconds(5))
        github.hooks[.access(to: "o/app")] = { [secrets, token] in
            try await secrets.save("ghp_new", for: token)
            throw GitHubError.tokenRefused
        }
        await #expect(throws: GitHubError.tokenRefused) { try await checks.check(token) }
        #expect(try status == .unchecked)
    }

    @Test func aGoodTokenIsCheckedEveryHourAndABadOneSooner() async throws {
        try store.addRepo("o/app")
        func checkedAt() throws -> Date? { try store.token(token).checkedAt }
        let loop = Task { await checks.run() }
        try await eventually("the loop sleeps") { clock.sleepers == 1 }
        #expect(try checkedAt() == t0)

        for _ in 0..<3 {
            clock.advance(by: .minutes(15))
            try await eventually("the loop sleeps") { clock.sleepers == 1 }
        }
        #expect(try checkedAt() == t0)
        github.change { $0.lacking = ["o/app": .administration] }
        clock.advance(by: .minutes(15))
        try await eventually("the check of the next hour") { try checkedAt() == t0 + .hours(1) && clock.sleepers == 1 }
        #expect(try status == .rejected)

        // The user gave it the permission on GitHub.
        github.change { $0.lacking = [:] }
        clock.advance(by: .minutes(15))
        try await eventually("it is good again") { try status == .ok }
        loop.cancel()
        await loop.value
    }
}

import Foundation
import RunnerWire

/// Asks GitHub what the tokens may do. What it says about a token is in the
/// database, and the rest is here until the engine stops.
actor TokenChecks {
    private static let every: Duration = .hours(1)
    /// For a token that did not pass. The user may give it a permission on
    /// GitHub, and jobs go on after the next check.
    private static let retry: Duration = .minutes(15)

    private let store: Store
    private let secrets: Secrets
    private let github: any GitHub
    private let clock: any EngineClock

    private var passedAt: [TokenRow.ID: Date] = [:]
    private var lacks: [TokenRow.ID: Lack] = [:]
    /// By "owner/name".
    private(set) var audiences: [String: Audience] = [:]

    init(store: Store, secrets: Secrets, github: any GitHub, clock: any EngineClock) {
        (self.store, self.secrets, self.github, self.clock) = (store, secrets, github, clock)
    }

    /// Checks the tokens until the task is cancelled.
    func run() async {
        while !Task.isCancelled {
            await checkDue()
            try? await clock.sleep(for: Self.retry)
        }
    }

    /// Checks every token that did not pass within the last hour, and those of
    /// a repository that waits for the user on GitHub.
    func checkDue() async {
        let repos = (try? store.repos()) ?? []
        for token in (try? store.tokens()) ?? [] where isDue(token, repos) {
            do {
                _ = try await check(token.id)
            } catch is VaultError {
            } catch {
                Log.warning("check the token \(token.name): \(error.reason)")
            }
        }
    }

    private func isDue(_ token: TokenRow, _ repos: [RepoRow]) -> Bool {
        guard token.status == .ok, let passed = passedAt[token.id] else { return true }
        if repos.contains(where: { $0.tokenID == token.id && !$0.acceptsPublic && audiences[$0.fullName] == .anyone }) { return true }
        return clock.now.since(passed) >= Self.every
    }

    /// Asks GitHub about a token and about every repository that is on and
    /// uses it. Notes the answer and returns when the token expires. Throws a
    /// `VaultError` when nobody can read the token.
    func check(_ id: TokenRow.ID) async throws -> Date? {
        let secret = try await secrets.secret(of: id)
        let savedAt = try store.token(id).savedAt
        let users = try store.repos().filter { $0.tokenID == id }
        let taking = users.filter(\.enabled)
        var expiry: Date?
        var failure: GitHubError?
        do {
            if users.isEmpty { expiry = try await github.expiry(ofToken: secret) }
            for repo in taking.isEmpty ? Array(users.prefix(1)) : taking {
                do {
                    let access = try await github.access(to: repo.fullName, token: secret)
                    audiences[repo.fullName] = access.audience
                    expiry = access.tokenExpiresAt ?? expiry
                    if let permission = access.lacks { throw GitHubError.lacks(Lack(permission: permission, repo: repo.fullName)) }
                    try store.noteApproval(in: repo.id, isAsked: access.audience == .approved, at: clock.now)
                } catch let error as GitHubError where error.isAboutOneRepo {
                    if failure == nil || failure?.lack == nil && error.lack != nil { failure = error }
                }
            }
        } catch let error as GitHubError {
            failure = error
        }
        // Somebody may have replaced it meanwhile.
        if try store.token(id).savedAt == savedAt { try note(id, failure, expiry) }
        if let failure { throw failure }
        return expiry
    }

    private func note(_ id: TokenRow.ID, _ failure: GitHubError?, _ expiry: Date?) throws {
        passedAt[id] = failure == nil ? clock.now : nil
        var status: Token.Status =
            switch failure {
            case nil: .ok
            case .tokenRefused, .lacks: .rejected
            default: .error
            }
        // Without an answer, a token that GitHub refused stays refused.
        if let failure, status == .error, failure.isSilence || failure.holdsRepoBack, try store.token(id).status == .rejected {
            status = .rejected
        } else {
            lacks[id] = failure?.lack
        }
        try store.noteCheck(ofToken: id, at: clock.now, status, expiresAt: expiry)
    }

    /// Notes that GitHub refused a token while the engine used it.
    func noteRefusal(ofToken id: TokenRow.ID, _ error: GitHubError) throws {
        lacks[id] = error.lack ?? lacks[id]
        try store.noteCheck(ofToken: id, at: clock.now, .rejected)
    }

    /// Why GitHub refuses a token. Nil when it does not say.
    func lack(of id: TokenRow.ID) -> Lack? { lacks[id] }

    /// Changes one setting of a public repository on GitHub. Throws a
    /// `VaultError` when nobody can read the token.
    func requireApproval(in repo: RepoRow, token id: TokenRow.ID) async throws {
        try await github.requireApproval(in: repo.fullName, token: try await secrets.secret(of: id))
        audiences[repo.fullName] = .approved
        try store.noteApproval(in: repo.id, isAsked: true, at: clock.now)
    }

    /// The repositories in which a token may set up a runner. Throws a
    /// `VaultError` when nobody can read the token.
    func reachableRepos(of id: TokenRow.ID) async throws -> [ReachableRepos.Repo] {
        try await github.reachableRepos(token: try await secrets.secret(of: id))
    }
}

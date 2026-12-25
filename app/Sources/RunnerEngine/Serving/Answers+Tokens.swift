import Foundation
import RunnerWire

let checkLimit: Duration = .seconds(30)
private let answerFirst = "macOS is asking you about the tokens. Answer its window first."

extension Answers {
    func tokens() throws -> TokenList {
        let repos = try store.repos()
        return TokenList(tokens: try store.tokens().map { token in
            Token(
                id: token.id, name: token.name, expiresAt: token.expiresAt, lastCheckedAt: token.checkedAt, lastStatus: token.status,
                usedBy: repos.filter { $0.tokenID == token.id }.map(\.fullName))
        })
    }

    // A secret goes to the vault only: never into the database, an answer or
    // the log.

    func addToken(_ draft: TokenDraft) async throws -> TokenCheck {
        let name = try TokenName.checked(draft.name)
        let secret = try oneWord(draft.secret)
        let id: Int64
        do {
            id = try store.addToken(name: name, at: clock.now)
        } catch StoreError.duplicate {
            throw Refusal("A token with this name exists. Pick another name, or replace that token.")
        }
        do {
            try await keep(secret, for: id)
        } catch {
            do {
                try store.deleteToken(id)
            } catch {
                Log.error("remove the row of token \(id): \(error.reason)")
            }
            throw error
        }
        note("added token \(name)")
        return try await askGitHub(id, secret)
    }

    func replaceToken(_ id: Token.ID, secret: String) async throws -> TokenCheck {
        let secret = try oneWord(secret)
        let token = try row(ofToken: id)
        try await keep(secret, for: id)
        note("replaced token \(token.name)")
        return try await askGitHub(id, secret)
    }

    func deleteToken(_ id: Token.ID) async throws -> Done {
        let token = try row(ofToken: id)
        let users = try names { $0.tokenID == id }
        guard users.isEmpty else {
            throw Refusal("This token is in use by \(users.joined(separator: ", ")). Pick another token there first.")
        }
        do {
            try await secrets.delete(id)
        } catch VaultError.busy {
            throw Refusal(answerFirst)
        }
        note("deleted token \(token.name)")
        return Done(message: "Deleted the token \(token.name).")
    }

    func checkToken(_ id: Token.ID) async throws -> TokenCheck {
        _ = try row(ofToken: id)
        return try await askGitHub(id, try await secret(ofToken: id))
    }

    func reachableRepos(ofToken id: Token.ID) async throws -> ReachableRepos {
        _ = try row(ofToken: id)
        _ = try await secret(ofToken: id)
        do {
            return ReachableRepos(repos: try await withTimeout(checkLimit) { [checks] in try await checks.reachableRepos(of: id) })
        } catch let error where error is GitHubError || error is TimedOut {
            Log.warning("list the repositories of token \(id): \(error.reason)")
            throw Refusal(error, so: "the repositories cannot be listed now")
        }
    }

    /// The user may take minutes to answer macOS. So the question goes on when
    /// the app goes away, and nobody waits for it when the engine stops.
    func unlockTokens() async throws -> Done {
        let (results, result) = AsyncStream<Result<Void, any Error>>.makeStream()
        Task {
            do {
                try await secrets.unlock()
                result.yield(.success(()))
            } catch {
                result.yield(.failure(error))
            }
            await changes.publish([.problems])
            await checks.checkDue()
            await changes.publish([.problems])
        }
        for await result in results {
            do {
                try result.get()
                return Done(message: "The runner can read its tokens again.")
            } catch VaultError.busy {
                throw Refusal("macOS is asking you already. Look for its window.")
            } catch let error as VaultError {
                Log.warning("unlock the tokens: \(error.reason)")
                throw Refusal("macOS still keeps the tokens from the runner. Jobs wait until you allow it.")
            }
        }
        throw CancellationError()
    }

    private func row(ofToken id: Token.ID) throws -> TokenRow {
        do {
            return try store.token(id)
        } catch StoreError.notFound {
            throw Refusal("This token does not exist any more.")
        }
    }

    /// Refuses when the token cannot be read.
    func secret(ofToken id: Token.ID) async throws -> String {
        do {
            return try await secrets.secret(of: id)
        } catch VaultError.missing {
            throw Refusal("The token is not in the keychain any more. Paste it again.")
        } catch is VaultError {
            throw Refusal("macOS keeps the token from the runner. Allow it first.")
        }
    }

    private func oneWord(_ pasted: String) throws(Refusal) -> String {
        let secret = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty, !secret.contains(where: \.isWhitespace) else { throw Refusal("Paste the token as one word, with no spaces.") }
        return secret
    }

    private func keep(_ secret: String, for id: Token.ID) async throws {
        do {
            try await secrets.save(secret, for: id)
        } catch VaultError.busy {
            throw Refusal(answerFirst)
        } catch VaultError.locked {
            throw Refusal("The keychain of this Mac is locked, so the token cannot be saved. Unlock it and try again.")
        } catch {
            Log.error("save token \(id): \(error.reason.replacingOccurrences(of: secret, with: "[token]"))")
            throw Refusal("The token could not be saved. The log says why.", .log)
        }
    }

    /// Checks a stored token and says the result in plain words. The check
    /// names the token, so that the app replaces one that GitHub refused right
    /// after it was added, instead of adding it twice.
    private func askGitHub(_ id: Token.ID, _ secret: String) async throws -> TokenCheck {
        do {
            let expiry = try await withTimeout(checkLimit) { [checks] in try await checks.check(id) }
            await changes.publish([.problems])
            guard let expiry else { return TokenCheck(id: id, accepted: true, message: "GitHub accepted the token. It has no expiry date.") }
            let day = expiry.day(in: timeZone, withYear: true)
            return TokenCheck(id: id, accepted: true, message: "GitHub accepted the token. It expires on \(day).")
        } catch {
            await changes.publish([.problems])
            return TokenCheck(id: id, accepted: false, message: try whatFailed(error, id, secret))
        }
    }

    private func whatFailed(_ error: any Error, _ id: Token.ID, _ secret: String) throws -> String {
        switch error {
        case GitHubError.tokenRefused:
            let isUsed = try store.repos().contains { $0.tokenID == id }
            return "GitHub refused the token. \(isUsed ? "Check that it is valid and can reach the repository." : "Copy it again, or make a new one.")"
        case GitHubError.lacks, GitHubError.noRepo: return error.reason
        default:
            // In case an error text ever holds the secret.
            Log.warning("check token \(id): \(error.reason.replacingOccurrences(of: secret, with: "[token]"))")
            return Refusal(error, so: "nobody checked the token yet. It is saved").sentence
        }
    }
}

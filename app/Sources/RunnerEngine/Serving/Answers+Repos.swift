import Foundation
import RunnerWire

private let gone = "This repository does not exist any more."

extension Answers {
    func repos() async throws -> RepoList {
        let audiences = await checks.audiences
        return RepoList(repos: try store.repos().map { Repo(id: $0.id, settings: $0.settings, audience: audiences[$0.fullName]) })
    }

    func requireApproval(in id: Repo.ID) async throws -> Done {
        let repo = try known(id)
        guard let token = repo.tokenID else { throw Refusal("Give \(repo.fullName) a token first.") }
        _ = try await secret(ofToken: token)
        do {
            try await withTimeout(checkLimit) { [checks] in try await checks.requireApproval(in: repo, token: token) }
        } catch let error where error is GitHubError || error is TimedOut {
            Log.warning("require approval in \(repo.fullName): \(error.reason)")
            guard let error = error as? GitHubError, !error.isSilence, !error.holdsRepoBack || error == .tokenRefused else {
                throw Refusal(error, so: "nothing was changed")
            }
            let text = "The token may not change this setting. Turn on “Require approval for all external contributors” on GitHub."
            throw Refusal(text, .github(path: "\(repo.fullName)/settings/actions"))
        }
        note("GitHub asks before pull requests from outside run in \(repo.fullName)")
        await changes.publish([.state, .problems])
        return Done(message: "GitHub now asks you before a pull request from outside runs.")
    }

    func acceptPublic(_ id: Repo.ID) async throws -> Done {
        let repo = try known(id)
        try store.acceptPublic(id)
        await changes.publish([.problems])
        return Done(message: "Pull requests from forks of \(repo.name) stay on GitHub.")
    }

    private func known(_ id: Repo.ID) throws -> RepoRow {
        do { return try store.repo(id) } catch StoreError.notFound { throw Refusal(gone) }
    }

    func addRepo(_ settings: RepoSettings) async throws -> Done {
        let id: Int64
        do {
            id = try store.addRepo(settings, at: clock.now)
        } catch StoreError.duplicate {
            let repo = try settings.checked()
            throw Refusal("\(repo.owner)/\(repo.name) is in the list already.")
        }
        let repo = try store.repo(id)
        note("added repository \(repo.fullName)")
        checkToken(of: repo)
        return Done(message: "Added \(repo.fullName).")
    }

    func updateRepo(_ id: Repo.ID, _ settings: RepoSettings) async throws -> Done {
        do {
            try store.updateRepo(id, settings)
        } catch StoreError.notFound {
            throw Refusal(gone)
        } catch StoreError.duplicate {
            throw Refusal("Another repository has this owner and name.")
        }
        await changes.publish([.state])
        let repo = try store.repo(id)
        checkToken(of: repo)
        return Done(message: "Saved \(repo.fullName).")
    }

    /// Learns what the token may do there, and whether everyone can see the
    /// repository. Nobody waits for it: the app gets the problems.
    private func checkToken(of repo: RepoRow) {
        guard repo.takesJobs, let id = repo.tokenID else { return }
        Task {
            do {
                _ = try await checks.check(id)
            } catch {
                Log.warning("check the token of \(repo.fullName): \(error.reason)")
            }
            await changes.publish([.problems])
        }
    }

    func deleteRepo(_ id: Repo.ID) async throws -> Done {
        do {
            try store.deleteRepo(id)
        } catch StoreError.notFound {
            throw Refusal(gone)
        }
        await changes.publish([.state])
        return Done(message: "Removed the repository and its job history.")
    }
}

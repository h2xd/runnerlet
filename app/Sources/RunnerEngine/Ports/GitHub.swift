import Foundation
import RunnerWire

/// The part of GitHub that the engine uses. `repo` is "owner/name", and
/// `token` the secret itself, which no error text ever holds.
protocol GitHub: Sendable {
    /// The jobs that wait for a runner, whatever labels they ask for.
    func queuedJobs(of repo: String, token: String) async throws -> [QueuedJob]
    /// Registers a runner for one job, and returns what it starts with.
    func jitConfig(for repo: String, token: String, runner: String, labels: [String]) async throws -> String
    func job(_ id: Int64, of repo: String, token: String) async throws -> JobReport
    func cancelRun(_ id: Int64, of repo: String, token: String) async throws
    /// Checks what the token may do with a repository.
    func access(to repo: String, token: String) async throws -> RepoAccess
    /// Whether a maintainer has to approve every pull request from outside
    /// before it runs a workflow. Only for a public repository.
    func requiresApproval(in repo: String, token: String) async throws -> Bool
    func requireApproval(in repo: String, token: String) async throws
    /// Checks that GitHub knows the token.
    func expiry(ofToken token: String) async throws -> Date?
    /// The repositories in which the token may set up a runner, the last push
    /// first.
    func reachableRepos(token: String) async throws -> [ReachableRepos.Repo]
    /// The newest release of GitHub's runner, like "2.338.2".
    func latestRunnerVersion() async throws -> String
}

enum GitHubError: Error, Equatable {
    /// The token is not valid, or may not do this.
    case tokenRefused
    /// The token is good, but without a permission that the runner needs.
    case lacks(Lack)
    /// There is no such repository, or the token does not reach it.
    case noRepo(String)
    case rateLimited(wait: Duration)
    /// The run cannot be cancelled, because it has ended.
    case runIsOver
    /// Another answer that is not a success.
    case refused(status: Int, message: String)
    /// No answer, or one that makes no sense. The text says why.
    case unreachable(String)
    /// This Mac has no internet.
    case offline

    /// Whether it makes no sense to ask again right away.
    var holdsRepoBack: Bool {
        switch self {
        case .tokenRefused, .lacks, .rateLimited: true
        case .noRepo, .runIsOver, .refused, .unreachable, .offline: false
        }
    }

    /// Whether GitHub gave no answer.
    var isSilence: Bool {
        switch self {
        case .unreachable, .offline: true
        case .refused(let status, _): status >= 500
        case .tokenRefused, .lacks, .noRepo, .rateLimited, .runIsOver: false
        }
    }

    /// Whether the token may still work for its other repositories.
    var isAboutOneRepo: Bool {
        switch self {
        case .lacks, .noRepo, .refused: true
        case .tokenRefused, .rateLimited, .runIsOver, .unreachable, .offline: false
        }
    }

    var lack: Lack? { if case .lacks(let lack) = self { lack } else { nil } }
}

/// A permission that a token does not have in a repository.
struct Lack: Sendable, Equatable {
    enum Permission: Sendable { case administration, actions }
    var permission: Permission
    var repo: String

    /// `token` begins the sentence, like "The token".
    func sentence(about token: String) -> String {
        switch permission {
        case .administration:
            "\(token) may not register runners in \(repo). Give it “Administration: Read and write” on GitHub."
        case .actions:
            "\(token) may not see the jobs of \(repo). Give it “Actions: Read and write” on GitHub."
        }
    }
}

struct RepoAccess: Sendable, Equatable {
    /// Nil means never, or that GitHub does not say.
    var tokenExpiresAt: Date?
    var audience = Audience.members
    /// What the runner needs and the token may not do.
    var lacks: Lack.Permission?
}

struct QueuedJob: Sendable, Equatable, Identifiable {
    var id: Int64
    var runID: Int64
    var workflow: String
    var name: String
    var branch: String
    var labels: [String]
    var origin = Origin.inside

    /// Who can have set it off.
    enum Origin: Sendable, Equatable {
        /// Of the repository itself, or of a private one.
        case inside
        /// A pull request from a fork of a public repository. GitHub can ask a
        /// maintainer first. The time is the one of the last start of its run.
        case fork(startedAt: Date)
        /// Something else that a fork set off, like `pull_request_target`.
        /// GitHub never asks about it.
        case forkUnasked

        var isFork: Bool { if case .fork = self { true } else { false } }
    }

    /// Whether this Mac may run it. Something from outside needs a yes, and
    /// GitHub asks only before runs that begin after its setting is on.
    /// `approvalSince` is nil when GitHub does not ask.
    func isAllowed(approvalSince: Date?) -> Bool {
        switch origin {
        case .inside: true
        case .fork(let start): approvalSince.map { start > $0 } ?? false
        case .forkUnasked: false
        }
    }
}

/// What GitHub knows about a job.
struct JobReport: Sendable, Equatable {
    enum State: Sendable, Equatable {
        case queued, running
        case over(Conclusion, at: Date?)
    }
    var state: State
    var steps: [JobSteps.Step]
    /// The name of the one that took it, which is the name of its VM here.
    var runner: String?
}

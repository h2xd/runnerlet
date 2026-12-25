import Foundation
import RunnerWire

@testable import EngineFakes
@testable import RunnerEngine

/// GitHub with the jobs of a scene, which go through their steps as time goes
/// by.
struct DemoGitHub: GitHub {
    static let missingRepo = "octo-org/storefrnt"
    static let publicRepo = "octo-org/website"
    static let refusedSecret = "demo-refused"

    let jobs = FakeGitHub()
    private let store: Store
    private let scene: Scene

    init(_ scene: Scene, _ store: Store) { (self.scene, self.store) = (scene, store) }

    static func secret(expiresIn days: Int) -> String { "demo-\(days)" }

    func queuedJobs(of repo: String, token: String) async throws -> [QueuedJob] {
        if token == Self.refusedSecret { throw GitHubError.tokenRefused }
        if repo == Self.missingRepo { throw GitHubError.refused(status: 404, message: "Not Found") }
        return try await jobs.queuedJobs(of: repo, token: token)
    }

    func jitConfig(for repo: String, token: String, runner: String, labels: [String]) async throws -> String {
        let config = try await jobs.jitConfig(for: repo, token: token, runner: runner, labels: labels)
        // GitHub gives the job to the runner that has just come.
        if let id = JobVM(VM(name: runner, startedAt: .now))?.job?.githubID { jobs.report(JobReport(state: .running, steps: []), for: id) }
        return config
    }

    func job(_ id: Int64, of repo: String, token: String) async throws -> JobReport {
        let known = try? await jobs.job(id, of: repo, token: token)
        guard let repoID = try store.repos().first(where: { $0.fullName == repo })?.id, let job = try store.job(repoID: repoID, githubID: id)
        else { throw GitHubError.refused(status: 404, message: "Not Found") }
        return JobReport(state: known?.state ?? .running, steps: Self.steps(of: job))
    }

    func cancelRun(_ id: Int64, of repo: String, token: String) async throws { try await jobs.cancelRun(id, of: repo, token: token) }

    func access(to repo: String, token: String) async throws -> RepoAccess {
        let expiry = try await expiry(ofToken: token)
        if repo == Self.missingRepo { throw GitHubError.noRepo(repo) }
        let audience: Audience = repo != Self.publicRepo ? .members : jobs.now.approvedRepos.contains(repo) ? .approved : .anyone
        return RepoAccess(tokenExpiresAt: expiry, audience: audience)
    }

    func requiresApproval(in repo: String, token: String) async throws -> Bool { try await jobs.requiresApproval(in: repo, token: token) }
    func requireApproval(in repo: String, token: String) async throws { try await jobs.requireApproval(in: repo, token: token) }

    func reachableRepos(token: String) async throws -> [ReachableRepos.Repo] {
        _ = try await expiry(ofToken: token)
        return ["octo-org/storefront", "octo-org/api", "octo-org/mobile-app", Self.publicRepo, "octo-org/docs"].map {
            ReachableRepos.Repo(name: $0, isPrivate: $0 != Self.publicRepo)
        }
    }

    func expiry(ofToken token: String) async throws -> Date? {
        guard let days = Int(token.replacing("demo-", with: "")) else { throw GitHubError.tokenRefused }
        return .now + .days(days)
    }

    func latestRunnerVersion() async throws -> String { "2.338.2" }

    private static let steps: [(name: String, seconds: Double)] = [
        ("Set up job", 4), ("Run actions/checkout@v5", 3), ("Set up Node.js", 9), ("Install dependencies", 74), ("Typecheck", 61),
        ("Test", 402), ("Build", 148), ("Post Run actions/checkout@v5", 1), ("Complete job", 1),
    ]

    /// A job that runs is at the step that its age reaches, but not past the
    /// tests. The steps of one that is over share its time.
    private static func steps(of job: JobRow) -> [JobSteps.Step] {
        let all = steps.reduce(0) { $0 + $1.seconds }
        let pace = job.finishedAt.map { $0.timeIntervalSince(job.startedAt) / all } ?? 1
        var start = job.startedAt
        var reached = false
        return steps.enumerated().map { at, step in
            let end = start + step.seconds * pace
            defer { start = end }
            if reached { return JobSteps.Step(number: at + 1, name: step.name, result: job.result == .failure ? .skipped : nil) }
            if job.finishedAt == nil, end > .now || step.name == "Test" {
                reached = true
                return JobSteps.Step(number: at + 1, name: step.name, result: .running, startedAt: start)
            }
            reached = job.result == .failure && step.name == "Test"
            return JobSteps.Step(number: at + 1, name: step.name, result: reached ? .failure : .success, startedAt: start, finishedAt: end)
        }
    }
}

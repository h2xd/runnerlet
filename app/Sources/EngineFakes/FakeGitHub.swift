import Foundation
import RunnerWire
import Synchronization
@testable import RunnerEngine

/// GitHub in memory. Without a hook, every token works for every repository.
final class FakeGitHub: GitHub {
    enum Call: Hashable, Sendable {
        case queuedJobs(of: String), jitConfig, job, cancelRun, access(to: String), expiry, reachableRepos, latestRunnerVersion
        case requiresApproval, requireApproval
    }

    struct Runner: Sendable, Equatable {
        var repo: String
        var name: String
        var labels: [String]
        var token: String
    }

    struct State: Sendable {
        fileprivate var queues: [String: [QueuedJob]] = [:]
        fileprivate var reports: [Int64: JobReport] = [:]
        /// Every runner that was registered, the oldest first.
        var runners: [Runner] = []
        var cancelledRuns: [Int64] = []
        /// When every token expires.
        var expiry: Date?
        var publicRepos: Set<String> = []
        /// Those of them where GitHub asks before a pull request from outside
        /// runs.
        var approvedRepos: Set<String> = []
        var lacking: [String: Lack.Permission] = [:]
        var reachable: [ReachableRepos.Repo] = []
        var runnerVersion = "2.338.2"
    }

    let hooks = Hooks<Call>()
    private let state = Mutex(State())

    var now: State { state.withLock { $0 } }
    func change<T: Sendable>(_ work: (inout State) -> T) -> T { state.withLock { work(&$0) } }

    /// A job begins to wait for a runner. Its run has the number of the job
    /// times ten.
    @discardableResult
    func queue(
        _ id: Int64, in repo: String, workflow: String = "CI", name: String = "test", branch: String = "main",
        labels: [String] = ["self-hosted", "mac-mini"], from origin: QueuedJob.Origin = .inside
    ) -> QueuedJob {
        let job = QueuedJob(id: id, runID: id * 10, workflow: workflow, name: name, branch: branch, labels: labels, origin: origin)
        change { state in
            state.queues[repo, default: []].append(job)
            state.reports[id] = JobReport(state: .queued, steps: [])
        }
        return job
    }

    func report(_ report: JobReport, for id: Int64) {
        change { state in
            state.reports[id] = report
            guard report.state != .queued else { return }
            for repo in state.queues.keys { state.queues[repo]?.removeAll { $0.id == id } }
        }
    }

    func finish(_ id: Int64, _ conclusion: Conclusion, at end: Date? = nil) {
        report(JobReport(state: .over(conclusion, at: end), steps: []), for: id)
    }

    func queuedJobs(of repo: String, token: String) async throws -> [QueuedJob] {
        try await hooks.run(.queuedJobs(of: repo))
        return now.queues[repo] ?? []
    }

    func jitConfig(for repo: String, token: String, runner: String, labels: [String]) async throws -> String {
        try await hooks.run(.jitConfig)
        change { $0.runners.append(Runner(repo: repo, name: runner, labels: labels, token: token)) }
        return "jit-for-\(runner)"
    }

    func job(_ id: Int64, of repo: String, token: String) async throws -> JobReport {
        try await hooks.run(.job)
        guard let report = now.reports[id] else { throw GitHubError.refused(status: 404, message: "Not Found") }
        return report
    }

    func cancelRun(_ id: Int64, of repo: String, token: String) async throws {
        try await hooks.run(.cancelRun)
        change { $0.cancelledRuns.append(id) }
    }

    func access(to repo: String, token: String) async throws -> RepoAccess {
        try await hooks.run(.access(to: repo))
        let now = now
        let audience: Audience = !now.publicRepos.contains(repo) ? .members : now.approvedRepos.contains(repo) ? .approved : .anyone
        return RepoAccess(tokenExpiresAt: now.expiry, audience: audience, lacks: now.lacking[repo])
    }

    func requiresApproval(in repo: String, token: String) async throws -> Bool {
        try await hooks.run(.requiresApproval)
        return now.approvedRepos.contains(repo)
    }

    func requireApproval(in repo: String, token: String) async throws {
        try await hooks.run(.requireApproval)
        change { _ = $0.approvedRepos.insert(repo) }
    }

    func expiry(ofToken token: String) async throws -> Date? {
        try await hooks.run(.expiry)
        return now.expiry
    }

    func reachableRepos(token: String) async throws -> [ReachableRepos.Repo] {
        try await hooks.run(.reachableRepos)
        return now.reachable
    }

    func latestRunnerVersion() async throws -> String {
        try await hooks.run(.latestRunnerVersion)
        return now.runnerVersion
    }
}

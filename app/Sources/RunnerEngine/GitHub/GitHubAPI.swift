import Foundation
import RunnerWire
import Synchronization

/// GitHub over its REST API.
struct GitHubAPI: GitHub {
    private static let reposPerPage = 100
    /// More than anyone reads in a list to pick from.
    private static let repoPages = 3

    private static let jobsPerPage = 100
    /// A matrix has at most 256 jobs, and a run may have several.
    private static let jobPages = 10

    private let base: String
    private let session: URLSession
    private let clock: any EngineClock
    private let lately = Lately()

    /// Takes over `configuration` and turns off everything that keeps data.
    init(
        base: URL = URL(string: "https://api.github.com")!, configuration: URLSessionConfiguration = .ephemeral,
        clock: any EngineClock = SystemClock()
    ) {
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 30
        var text = base.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        (self.base, self.session, self.clock) = (text, URLSession(configuration: configuration), clock)
    }

    func queuedJobs(of repo: String, token: String) async throws -> [QueuedJob] {
        let folder = "/repos/\(repo)/actions/runs"
        var paths: Set<String> = []
        func list<T: Decodable, Item: Sendable>(_ path: String, _ items: (T) -> [Item]) async throws -> [Item] {
            paths.insert(folder + path)
            return try await getAgain(folder + path, token: token, items)
        }
        var runs: [RunList.Run] = []
        for status in ["queued", "in_progress"] {
            let found = try await list("?status=\(status)&per_page=20") { (list: RunList) in list.workflow_runs ?? [] }
            for run in found where !runs.contains(where: { $0.id == run.id }) { runs.append(run) }
        }
        var queued: [QueuedJob] = []
        for run in runs {
            for page in 1...Self.jobPages {
                let path = "/\(run.id)/jobs?filter=latest&per_page=\(Self.jobsPerPage)\(page == 1 ? "" : "&page=\(page)")"
                let found = try await list(path) { (list: JobList) in
                    let jobs = list.jobs ?? []
                    return [JobPage(queued: jobs.filter { $0.status == "queued" }.map { $0.queued(in: run) }, isFull: jobs.count == Self.jobsPerPage)]
                }
                queued += found.flatMap(\.queued)
                guard found.contains(where: \.isFull) else { break }
            }
        }
        lately.keep(only: paths, in: folder)
        return queued
    }

    func jitConfig(for repo: String, token: String, runner: String, labels: [String]) async throws -> String {
        let path = "/repos/\(repo)/actions/runners/generate-jitconfig"
        let body = try JSONEncoder().encode(JITRequest(name: runner, labels: labels))
        let answer: JITAnswer
        do {
            answer = try decode(try await send("POST", path, token: token, body: body).data, "POST", path)
        } catch let error as GitHubError where error.isNo {
            throw GitHubError.lacks(Lack(permission: .administration, repo: repo))
        }
        guard let config = answer.encoded_jit_config, !config.isEmpty else {
            throw GitHubError.unreachable("github POST \(path): empty encoded_jit_config")
        }
        return config
    }

    func job(_ id: Int64, of repo: String, token: String) async throws -> JobReport {
        let job: JobAnswer = try await get("/repos/\(repo)/actions/jobs/\(id)", token: token)
        let state: JobReport.State =
            if let word = job.conclusion, !word.isEmpty {
                .over(Conclusion(word), at: job.completed_at)
            } else if job.status == "queued" {
                .queued
            } else {
                .running
            }
        return JobReport(state: state, steps: (job.steps ?? []).map(\.step), runner: job.runner_name)
    }

    func cancelRun(_ id: Int64, of repo: String, token: String) async throws {
        do {
            _ = try await send("POST", "/repos/\(repo)/actions/runs/\(id)/cancel", token: token)
        } catch GitHubError.refused(status: 409, message: _) {
            throw GitHubError.runIsOver
        } catch GitHubError.refused(status: 404, message: _) {
            // GitHub answers 404 when the token may not see or change the run.
            throw GitHubError.tokenRefused
        }
    }

    func access(to repo: String, token: String) async throws -> RepoAccess {
        let path = "/repos/\(repo)"
        let (response, data): (HTTPURLResponse, Data)
        do {
            (response, data) = try await send("GET", path, token: token)
        } catch GitHubError.refused(status: 404, message: _) {
            throw GitHubError.noRepo(repo)
        }
        let about: RepoAnswer = try decode(data, "GET", path)
        var access = RepoAccess(tokenExpiresAt: try expiry(in: response, of: token, "GET", path))
        for (list, permission) in [("runners", Lack.Permission.administration), ("runs", .actions)] where access.lacks == nil {
            do {
                _ = try await send("GET", "\(path)/actions/\(list)?per_page=1", token: token)
            } catch let error as GitHubError where error.isNo {
                access.lacks = permission
            }
        }
        if about.private == false {
            let asks = access.lacks == nil ? try await requiresApproval(in: repo, token: token) : false
            access.audience = asks ? .approved : .anyone
        }
        return access
    }

    func requiresApproval(in repo: String, token: String) async throws -> Bool {
        do {
            return try await getAgain(Self.approval(repo), token: token) { (now: Approval) in [now] } == [.everyone]
        } catch let error as GitHubError where error.isNo {
            return false
        }
    }

    func requireApproval(in repo: String, token: String) async throws {
        _ = try await send("PUT", Self.approval(repo), token: token, body: JSONEncoder().encode(Approval.everyone))
    }

    private static func approval(_ repo: String) -> String { "/repos/\(repo)/actions/permissions/fork-pr-contributor-approval" }

    func expiry(ofToken token: String) async throws -> Date? {
        let response = try await send("GET", "/user", token: token).response
        return try expiry(in: response, of: token, "GET", "/user")
    }

    func reachableRepos(token: String) async throws -> [ReachableRepos.Repo] {
        var repos: [ReachableRepos.Repo] = []
        for page in 1...Self.repoPages {
            let answers: [RepoAnswer] = try await get("/user/repos?per_page=\(Self.reposPerPage)&sort=pushed&page=\(page)", token: token)
            for repo in answers where repo.takesRunners {
                // A push between two pages moves a repository to the next one.
                guard let name = repo.full_name, !repos.contains(where: { $0.name == name }) else { continue }
                repos.append(ReachableRepos.Repo(name: name, isPrivate: repo.private ?? true))
            }
            if answers.count < Self.reposPerPage { break }
        }
        return repos
    }

    private func expiry(in response: HTTPURLResponse, of token: String, _ method: String, _ path: String) throws -> Date? {
        let name = "github-authentication-token-expiration"
        guard let value = response.value(forHTTPHeaderField: name), !value.isEmpty else { return nil }
        guard let date = Self.expiryDate(value) else {
            throw GitHubError.unreachable("github \(method) \(path): bad \(name) header \"\(redact(value, token))\"")
        }
        return date
    }

    func latestRunnerVersion() async throws -> String {
        let release: Release = try await get("/repos/actions/runner/releases/latest", token: nil)
        var version = release.tag_name ?? ""
        if version.hasPrefix("v") { version.removeFirst() }
        guard !version.isEmpty else { throw GitHubError.unreachable("github: latest actions/runner release has no tag") }
        return version
    }

    /// GitHub writes "2026-12-31 23:59:59 UTC", or a zone like "-0800".
    private static func expiryDate(_ value: String) -> Date? {
        let parts = value.split(separator: " ")
        guard parts.count == 3 else { return nil }
        let zone = parts[2] == "UTC" || parts[2] == "GMT" ? "Z" : String(parts[2])
        return try? Date("\(parts[0])T\(parts[1])\(zone)", strategy: .iso8601)
    }

    /// Asks for something that is asked for all the time. GitHub says when it
    /// is still the same, which does not count towards the rate limit.
    private func getAgain<T: Decodable, Item: Sendable>(_ path: String, token: String, _ items: (T) -> [Item]) async throws -> [Item] {
        let known = lately[path]
        let (response, data) = try await send("GET", path, token: token, unless: known?.tag)
        if response.statusCode == 304, let items = known?.items as? [Item] { return items }
        let items = items(try decode(data, "GET", path))
        lately[path] = response.value(forHTTPHeaderField: "ETag").map { Lately.Answer(tag: $0, items: items) }
        return items
    }

    private func get<T: Decodable>(_ path: String, token: String?) async throws -> T {
        try decode(try await send("GET", path, token: token).data, "GET", path)
    }

    private func decode<T: Decodable>(_ data: Data, _ method: String, _ path: String) throws -> T {
        do {
            return try JSONDecoder.isoDates.decode(T.self, from: data)
        } catch {
            throw GitHubError.unreachable("github \(method) \(path): bad JSON")
        }
    }

    /// One request. Every answer that is not a success throws. With a `tag`,
    /// GitHub answers 304 and nothing else when its answer is still that one.
    private func send(_ method: String, _ path: String, token: String?, body: Data? = nil, unless tag: String? = nil) async throws
        -> (response: HTTPURLResponse, data: Data)
    {
        guard let url = URL(string: base + path) else { throw GitHubError.unreachable("github \(method) \(path): bad address") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Runnerlet", forHTTPHeaderField: "User-Agent")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue(tag, forHTTPHeaderField: "If-None-Match")
        let authorization = token.map { "Bearer \($0)" }
        request.setValue(authorization, forHTTPHeaderField: "Authorization")

        let response: HTTPURLResponse
        let data: Data
        do {
            let (body, answer) = try await session.data(for: request, delegate: Redirects(authorization: authorization))
            guard let answer = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            (data, response) = (body, answer)
        } catch {
            try Task.checkCancellation()
            if let code = (error as? URLError)?.code, [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(code) {
                throw GitHubError.offline
            }
            var reason = error.localizedDescription
            if reason.hasSuffix(".") { reason.removeLast() }
            throw GitHubError.unreachable(redact("github \(method) \(path): \(reason)", token))
        }

        let status = response.statusCode
        if 200..<300 ~= status || status == 304 && tag != nil { return (response, data) }
        if let wait = rateLimitWait(response) { throw GitHubError.rateLimited(wait: wait) }
        let message = (try? JSONDecoder().decode(Refusal.self, from: data))?.message ?? ""
        // When too many requests come at once, GitHub may say so only in words.
        if status == 403, message.localizedCaseInsensitiveContains("rate limit") { throw GitHubError.rateLimited(wait: .minutes(1)) }
        if status == 401 || status == 403 { throw GitHubError.tokenRefused }
        throw GitHubError.refused(status: status, message: redact(message, token).line(upTo: 200))
    }

    /// GitHub sends x-ratelimit-reset on every answer, so a 403 that still
    /// has requests left is about permissions and not about the rate.
    private func rateLimitWait(_ response: HTTPURLResponse) -> Duration? {
        let status = response.statusCode
        guard status == 403 || status == 429 else { return nil }
        func number(_ header: String) -> Int? { response.value(forHTTPHeaderField: header).flatMap { Int($0) } }
        if let seconds = number("Retry-After"), seconds >= 0 { return .seconds(seconds) }
        if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0", let reset = number("x-ratelimit-reset") {
            return max(Date(timeIntervalSince1970: TimeInterval(reset)).since(clock.now), .seconds(1))
        }
        return status == 429 ? .minutes(1) : nil
    }

    private func redact(_ text: String, _ token: String?) -> String {
        guard let token, !token.isEmpty else { return text }
        return text.replacing(token, with: "[token]")
    }
}

/// The last answers of GitHub, by path, with only what the engine reads.
private final class Lately: Sendable {
    struct Answer: Sendable {
        /// Stands for exactly this answer.
        var tag: String
        var items: any Sendable
    }

    private let answers = Mutex<[String: Answer]>([:])

    subscript(path: String) -> Answer? {
        get { answers.withLock { $0[path] } }
        set { answers.withLock { $0[path] = newValue } }
    }

    /// Forgets the runs that are over.
    func keep(only paths: Set<String>, in folder: String) {
        answers.withLock { answers in answers = answers.filter { !$0.key.hasPrefix(folder) || paths.contains($0.key) } }
    }
}

/// Keeps the token on a redirect to the same server, which GitHub sends for a
/// renamed repository. URLSession drops it, and it must not go anywhere else.
private final class Redirects: NSObject, URLSessionTaskDelegate {
    let authorization: String?

    init(authorization: String?) { self.authorization = authorization }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        var next = request
        let (from, to) = (task.originalRequest?.url, request.url)
        let same = from?.scheme == to?.scheme && from?.host() == to?.host() && from?.port == to?.port
        next.setValue(same ? authorization : nil, forHTTPHeaderField: "Authorization")
        return next
    }
}

extension GitHubError {
    /// How GitHub refuses a request to a repository that the token reaches.
    fileprivate var isNo: Bool {
        switch self {
        case .tokenRefused, .refused(status: 404, message: _): true
        default: false
        }
    }
}

extension JSONDecoder {
    /// Reads dates as GitHub and Apple's container tool write them.
    static var isoDates: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { try Date($0.singleValueContainer().decode(String.self), strategy: .iso8601) }
        return decoder
    }
}

// The names are the ones of GitHub's JSON.

private struct RepoAnswer: Decodable {
    struct Permissions: Decodable { var admin: Bool? }
    var full_name: String?
    var `private`: Bool?
    var archived: Bool?
    var disabled: Bool?
    var permissions: Permissions?

    var takesRunners: Bool { archived != true && disabled != true && permissions?.admin != false }
}

private struct RunList: Decodable {
    struct Run: Decodable, Sendable {
        struct Place: Decodable, Sendable {
            var id: Int64
            var `private`: Bool?
        }
        var id: Int64
        var event: String?
        /// Begins again when a maintainer runs it again.
        var run_started_at: Date?
        var repository: Place?
        /// Where its code is. Nil when the fork is deleted.
        var head_repository: Place?

        /// What GitHub leaves out counts as a fork.
        var origin: QueuedJob.Origin {
            if let repository, repository.private == true || head_repository?.id == repository.id { return .inside }
            return event == "pull_request" ? .fork(startedAt: run_started_at ?? .distantPast) : .forkUnasked
        }
    }
    var workflow_runs: [Run]?
}

/// Whose pull requests from outside wait for a maintainer.
private struct Approval: Codable, Equatable {
    var approval_policy: String
    static let everyone = Approval(approval_policy: "all_external_contributors")
}

/// What the engine reads in one page of the jobs of a run.
private struct JobPage: Sendable {
    var queued: [QueuedJob]
    var isFull: Bool
}

private struct JobList: Decodable {
    var jobs: [JobAnswer]?
}

private struct JobAnswer: Decodable {
    struct Step: Decodable {
        var number: Int
        var name: String
        var status: String?
        var conclusion: String?
        var started_at: Date?
        var completed_at: Date?

        var step: JobSteps.Step {
            let result: JobResult? =
                if let conclusion, !conclusion.isEmpty {
                    JobResult(conclusion: conclusion)
                } else {
                    switch status {
                    case "in_progress": .running
                    case "completed": .unknown
                    default: nil
                    }
                }
            return JobSteps.Step(number: number, name: name.line(), result: result, startedAt: started_at, finishedAt: completed_at)
        }
    }

    var id: Int64
    var run_id: Int64?
    var name: String?
    var workflow_name: String?
    var head_branch: String?
    var labels: [String]?
    var status: String?
    var conclusion: String?
    var completed_at: Date?
    var runner_name: String?
    var steps: [Step]?

    func queued(in run: RunList.Run) -> QueuedJob {
        QueuedJob(
            id: id, runID: run_id ?? run.id, workflow: (workflow_name ?? "").line(), name: (name ?? "").line(), branch: (head_branch ?? "").line(),
            labels: labels ?? [], origin: run.origin)
    }
}

private struct JITRequest: Encodable {
    var name: String
    var runner_group_id = 1
    var labels: [String]
}

private struct JITAnswer: Decodable { var encoded_jit_config: String? }
private struct Release: Decodable { var tag_name: String? }
private struct Refusal: Decodable { var message: String? }

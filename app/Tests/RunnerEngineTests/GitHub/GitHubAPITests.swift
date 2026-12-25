import Foundation
import RunnerWire
import Synchronization
import Testing

@testable import RunnerEngine

private let token = "ghp_secretTOKENvalue123"
private let repo = "octo-org/shop"

private struct Answer: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var body = "{}"
    var redirectTo: String?
}

private struct Request: Sendable {
    /// "METHOD /path?query"
    var line: String
    var headers: [String: String]
    var body: String
}

/// A GitHub behind URLSession, one per host, so that tests run side by side.
private final class Server: Sendable {
    private static let all = Mutex<[String: Server]>([:])

    let host = "\(UUID().uuidString.lowercased()).test"
    private let seen = Mutex<[Request]>([])
    private let answer: @Sendable (Request) throws -> Answer?

    var requests: [Request] { seen.withLock { $0 } }

    /// A nil answer never comes.
    init(_ answer: @escaping @Sendable (Request) throws -> Answer?) {
        self.answer = answer
        Self.all.withLock { $0[host] = self }
    }

    func api(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> GitHubAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return GitHubAPI(base: URL(string: "https://\(host)/")!, configuration: configuration, clock: FixedClock(now: now))
    }

    private final class Stub: URLProtocol {
        override static func canInit(with request: URLRequest) -> Bool { true }
        override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let url = request.url!
            guard let server = Server.all.withLock({ $0[url.host()!] }) else { return }
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
                stream.close()
            }
            let query = url.query().map { "?\($0)" } ?? ""
            let seen = Request(
                line: "\(request.httpMethod!) \(url.path())\(query)", headers: request.allHTTPHeaderFields ?? [:],
                body: String(decoding: body, as: UTF8.self))
            server.seen.withLock { $0.append(seen) }
            do {
                guard let answer = try server.answer(seen) else { return }
                let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
                if let target = answer.redirectTo {
                    client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
                    return
                }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }
}

private struct FixedClock: EngineClock {
    var now: Date
    func sleep(for duration: Duration) async throws {}
}

private func failure(of work: () async throws -> some Sendable) async -> GitHubError? {
    do {
        _ = try await work()
        return nil
    } catch {
        return error as? GitHubError
    }
}

/// A run of a private repository.
private func run(_ id: Int) -> String { #"{"id":\#(id),"repository":{"id":7,"private":true}}"# }

@Test func queuedJobsComeFromQueuedAndRunningRuns() async throws {
    let server = Server { request in
        if request.line.contains("status=queued") { return Answer(body: #"{"workflow_runs":[\#(run(10)),\#(run(20))]}"#) }
        if request.line.contains("status=in_progress") { return Answer(body: #"{"workflow_runs":[\#(run(20))]}"#) }
        if request.line.contains("/runs/10/") {
            return Answer(body: #"""
                {"jobs":[{"id":1,"run_id":10,"workflow_name":"CI","name":"test","head_branch":"main","labels":["self-hosted","mac-mini"],"status":"queued"},
                         {"id":2,"run_id":10,"status":"in_progress","labels":[]}]}
                """#)
        }
        return Answer(body: #"{"jobs":[{"id":3,"run_id":20,"workflow_name":null,"head_branch":null,"labels":["x"],"status":"queued"}]}"#)
    }
    let jobs = try await server.api().queuedJobs(of: repo, token: token)
    #expect(jobs == [
        QueuedJob(id: 1, runID: 10, workflow: "CI", name: "test", branch: "main", labels: ["self-hosted", "mac-mini"]),
        QueuedJob(id: 3, runID: 20, workflow: "", name: "", branch: "", labels: ["x"]),
    ])
    #expect(server.requests.map(\.line) == [
        "GET /repos/octo-org/shop/actions/runs?status=queued&per_page=20",
        "GET /repos/octo-org/shop/actions/runs?status=in_progress&per_page=20",
        "GET /repos/octo-org/shop/actions/runs/10/jobs?filter=latest&per_page=100",
        "GET /repos/octo-org/shop/actions/runs/20/jobs?filter=latest&per_page=100",
    ])
    let headers = server.requests[0].headers
    #expect(headers["Authorization"] == "Bearer \(token)")
    #expect(headers["Accept"] == "application/vnd.github+json")
    #expect(headers["X-GitHub-Api-Version"] == "2022-11-28")
    #expect(headers["User-Agent"] == "Runnerlet")
}

/// A matrix can have more jobs than one page holds.
@Test func theJobsOfALargeRunComeInPages() async throws {
    let path = "/repos/octo-org/shop/actions/runs"
    let server = Server { request in
        if request.line.contains("status=") { return Answer(body: request.line.contains("=queued") ? #"{"workflow_runs":[\#(run(10))]}"# : "{}") }
        let isSecond = request.line.hasSuffix("&page=2")
        let jobs = (isSecond ? 101...130 : 1...100).map { #"{"id":\#($0),"run_id":10,"status":"\#($0 > 98 ? "queued" : "completed")"}"# }
        return Answer(body: #"{"jobs":[\#(jobs.joined(separator: ","))]}"#)
    }
    let jobs = try await server.api().queuedJobs(of: repo, token: token)
    #expect(jobs.map(\.id) == Array(99...130))
    #expect(server.requests.map(\.line).suffix(2) == [
        "GET \(path)/10/jobs?filter=latest&per_page=100", "GET \(path)/10/jobs?filter=latest&per_page=100&page=2",
    ])
}

@Test func aRunnerIsRegisteredInTheDefaultGroup() async throws {
    let server = Server { _ in Answer(status: 201, body: #"{"encoded_jit_config":"abc"}"#) }
    #expect(try await server.api().jitConfig(for: repo, token: token, runner: "gha-1", labels: ["mac-mini"]) == "abc")
    let request = try #require(server.requests.first)
    #expect(request.line == "POST /repos/octo-org/shop/actions/runners/generate-jitconfig")
    #expect(request.headers["Content-Type"] == "application/json")
    let body = try #require(try JSONSerialization.jsonObject(with: Data(request.body.utf8)) as? [String: Any])
    #expect(body["name"] as? String == "gha-1")
    #expect(body["runner_group_id"] as? Int == 1)
    #expect(body["labels"] as? [String] == ["mac-mini"])
}

@Test func anEmptyRunnerConfigIsAnError() async {
    let server = Server { _ in Answer(status: 201) }
    let error = await failure { try await server.api().jitConfig(for: repo, token: token, runner: "n", labels: []) }
    #expect(error == .unreachable("github POST /repos/octo-org/shop/actions/runners/generate-jitconfig: empty encoded_jit_config"))
}

@Test func aJobAndItsStepsAreRead() async throws {
    let server = Server { _ in
        Answer(body: #"""
            {"id":7,"status":"in_progress","conclusion":null,"completed_at":null,"runner_name":"gha-1-7-beef","steps":[
              {"number":1,"name":"Set up job","status":"completed","conclusion":"success",
               "started_at":"2026-11-14T10:00:00.000Z","completed_at":"2026-11-14T02:00:02-08:00"},
              {"number":2,"name":"Typecheck","status":"in_progress","conclusion":null,"started_at":"2026-11-14T10:00:02Z","completed_at":null},
              {"number":3,"name":"Test","status":"queued","conclusion":null,"started_at":null,"completed_at":null},
              {"number":4,"name":"Post","status":"completed","conclusion":"skipped"}]}
            """#)
    }
    let start = try Date("2026-11-14T10:00:00Z", strategy: .iso8601)
    let report = try await server.api().job(7, of: repo, token: token)
    #expect(report.state == .running && report.runner == "gha-1-7-beef")
    #expect(report.steps == [
        JobSteps.Step(number: 1, name: "Set up job", result: .success, startedAt: start, finishedAt: start + .seconds(2)),
        JobSteps.Step(number: 2, name: "Typecheck", result: .running, startedAt: start + .seconds(2)),
        JobSteps.Step(number: 3, name: "Test", result: nil),
        JobSteps.Step(number: 4, name: "Post", result: .skipped),
    ])
    #expect(server.requests.map(\.line) == ["GET /repos/octo-org/shop/actions/jobs/7"])
}

@Test func theStateOfAJobFollowsItsWords() async throws {
    let cases: [(String, JobReport.State)] = [
        (#""status":"queued""#, .queued),
        (#""status":"waiting""#, .running),
        (#""status":"completed","conclusion":"failure","completed_at":"2027-01-15T08:00:00Z""#,
         .over("failure", at: Date(timeIntervalSince1970: 1_800_000_000))),
    ]
    for (fields, state) in cases {
        let server = Server { _ in Answer(body: #"{"id":7,"# + fields + "}") }
        #expect(try await server.api().job(7, of: repo, token: token).state == state)
    }
}

@Test func cancellingARunMapsItsAnswers() async throws {
    let cases: [(Int, GitHubError?)] = [
        (202, nil), (409, .runIsOver), (404, .tokenRefused), (403, .tokenRefused), (500, .refused(status: 500, message: "")),
    ]
    for (status, expected) in cases {
        let server = Server { _ in Answer(status: status) }
        #expect(await failure { try await server.api().cancelRun(50, of: repo, token: token) } == expected)
        #expect(server.requests.map(\.line) == ["POST /repos/octo-org/shop/actions/runs/50/cancel"])
    }
}

@Test func rateLimitsSayHowLongToWait() async {
    let now = 1_800_000_000
    let cases: [(Int, [String: String], GitHubError)] = [
        (429, ["Retry-After": "30"], .rateLimited(wait: .seconds(30))),
        (403, ["Retry-After": "5"], .rateLimited(wait: .seconds(5))),
        (403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(now + 120)"], .rateLimited(wait: .seconds(120))),
        (403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(now - 120)"], .rateLimited(wait: .seconds(1))),
        (429, [:], .rateLimited(wait: .seconds(60))),
        (403, ["X-RateLimit-Remaining": "4999", "X-RateLimit-Reset": "1"], .tokenRefused),
        (401, [:], .tokenRefused),
    ]
    for (status, headers, expected) in cases {
        let server = Server { _ in Answer(status: status, headers: headers) }
        #expect(await failure { try await server.api().queuedJobs(of: repo, token: token) } == expected)
    }
}

/// The second limit of GitHub comes without a header.
@Test func aRateLimitThatOnlyTheTextNamesIsNoRefusedToken() async {
    let server = Server { _ in Answer(status: 403, body: #"{"message":"You have exceeded a secondary rate limit. Please wait a few minutes."}"#) }
    #expect(await failure { try await server.api().queuedJobs(of: repo, token: token) } == .rateLimited(wait: .minutes(1)))
}

@Test func errorTextsNeverHoldTheToken() async {
    let long = String(repeating: "x", count: 190)
    let echoing = Server { _ in Answer(status: 500, body: #"{"message":""# + long + " " + token + #""}"#) }
    let refused = await failure { try await echoing.api().access(to: repo, token: token) }
    #expect(refused == .refused(status: 500, message: String((long + " [token]").prefix(200))))

    let broken = Server { _ in throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "bad header \(token)."]) }
    let unreachable = await failure { try await broken.api().access(to: repo, token: token) }
    #expect(unreachable == .unreachable("github GET /repos/octo-org/shop: bad header [token]"))
}

@Test func aMacWithoutInternetIsNotAProblemOfGitHub() async {
    let cases: [(URLError.Code, Bool)] = [(.notConnectedToInternet, true), (.dataNotAllowed, true), (.timedOut, false), (.cannotFindHost, false)]
    for (code, isOffline) in cases {
        let server = Server { _ in throw URLError(code) }
        let error = await failure { try await server.api().access(to: repo, token: token) }
        #expect((error == .offline) == isOffline, "\(code)")
    }
}

@Test func badJSONIsAnAnswerThatMakesNoSense() async {
    let server = Server { _ in Answer(body: "<html>") }
    let error = await failure { try await server.api().latestRunnerVersion() }
    #expect(error == .unreachable("github GET /repos/actions/runner/releases/latest: bad JSON"))
}

@Test func theExpiryOfATokenComesFromAHeader() async throws {
    let end = try Date("2026-12-31T23:59:59Z", strategy: .iso8601)
    let cases: [(String?, Date?)] = [(nil, nil), ("2026-12-31 23:59:59 UTC", end), ("2026-12-31 15:59:59 -0800", end)]
    for (header, date) in cases {
        let server = Server { _ in Answer(headers: header.map { ["github-authentication-token-expiration": $0] } ?? [:]) }
        #expect(try await server.api().access(to: repo, token: token).tokenExpiresAt == date)
    }
    let known = Server { $0.line == "GET /user" ? Answer(headers: ["github-authentication-token-expiration": "2026-12-31 23:59:59 UTC"]) : Answer(status: 404) }
    #expect(try await known.api().expiry(ofToken: token) == end)
    let server = Server { _ in Answer(headers: ["github-authentication-token-expiration": "soon"]) }
    let error = await failure { try await server.api().access(to: repo, token: token) }
    #expect(error == .unreachable(#"github GET /repos/octo-org/shop: bad github-authentication-token-expiration header "soon""#))
}

@Test func aCheckAsksForAllThatTheRunnerNeeds() async throws {
    let paths = ["/repos/\(repo)", "/repos/\(repo)/actions/runners?per_page=1", "/repos/\(repo)/actions/runs?per_page=1"]
    let known = #"{"full_name":"octo-org/shop","private":false}"#
    let approval = "/repos/\(repo)/actions/permissions/fork-pr-contributor-approval"
    let cases: [([Int], RepoAccess)] = [
        ([200, 200, 200, 200], RepoAccess(audience: .approved)),
        ([200, 200, 200, 403], RepoAccess(audience: .anyone)),
        ([200, 200, 200, 404], RepoAccess(audience: .anyone)),
        ([200, 403, 200, 200], RepoAccess(audience: .anyone, lacks: .administration)),
        ([200, 404, 403, 200], RepoAccess(audience: .anyone, lacks: .administration)),
        ([200, 200, 403, 200], RepoAccess(audience: .anyone, lacks: .actions)),
        ([200, 200, 404, 200], RepoAccess(audience: .anyone, lacks: .actions)),
    ]
    for (statuses, expected) in cases {
        let server = Server { request in
            let at = (paths + [approval]).firstIndex { request.line == "GET \($0)" }!
            return Answer(status: statuses[at], body: at == 0 ? known : at == 3 ? #"{"approval_policy":"all_external_contributors"}"# : "{}")
        }
        #expect(try await server.api().access(to: repo, token: token) == expected)
    }

    let quiet = Server { _ in Answer() }
    #expect(try await quiet.api().access(to: repo, token: token) == RepoAccess(audience: .members), "nobody is alarmed for nothing")
    #expect(quiet.requests.map(\.line) == paths.map { "GET \($0)" })
    let hidden = Server { _ in Answer(status: 404) }
    #expect(await failure { try await hidden.api().access(to: repo, token: token) } == .noRepo(repo))
    let down = Server { $0.line.contains("/runs") ? Answer(status: 502) : Answer(body: known) }
    #expect(await failure { try await down.api().access(to: repo, token: token) } == .refused(status: 502, message: ""))
}

/// The fields are the ones that GitHub sent for vercel/next.js.
@Test func aRunFromAForkIsNotLikeOneOfTheRepository() async throws {
    let open = #""repository":{"id":7,"private":false}"#, start = try Date("2027-01-15T08:00:00Z", strategy: .iso8601)
    let runs: [(String, QueuedJob.Origin)] = [
        (#""event":"push","head_repository":{"id":7},\#(open)"#, .inside),
        (#""event":"pull_request","head_repository":{"id":7},\#(open)"#, .inside),
        (#""event":"pull_request","run_started_at":"2027-01-15T08:00:00Z","head_repository":{"id":8},\#(open)"#, .fork(startedAt: start)),
        (#""event":"pull_request","head_repository":null,\#(open)"#, .fork(startedAt: .distantPast)),
        (#""event":"pull_request_target","head_repository":{"id":8},\#(open)"#, .forkUnasked),
        (#""event":"workflow_run","head_repository":{"id":8},\#(open)"#, .forkUnasked),
        (#""event":"pull_request","head_repository":{"id":8},"repository":{"id":7,"private":true}"#, .inside),
        (#""event":"push""#, .forkUnasked),
    ]
    let list = runs.enumerated().map { #"{"id":\#($0.offset),\#($0.element.0)}"# }.joined(separator: ",")
    let server = Server { request in
        if request.line.contains("status=queued") { return Answer(body: #"{"workflow_runs":[\#(list)]}"#) }
        if request.line.contains("status=") { return Answer(body: "{}") }
        let run = request.line.split(separator: "/")[6]
        return Answer(body: #"{"jobs":[{"id":\#(run),"labels":[],"status":"queued"}]}"#)
    }
    #expect(try await server.api().queuedJobs(of: repo, token: token).map(\.origin) == runs.map(\.1))
}

@Test func onlyTheStrictestRuleAsksAboutEverybody() async throws {
    let path = "/repos/octo-org/shop/actions/permissions/fork-pr-contributor-approval"
    for (policy, isAsked) in [("all_external_contributors", true), ("first_time_contributors", false), ("first_time_contributors_new_to_github", false)] {
        let server = Server { _ in Answer(body: #"{"approval_policy":"\#(policy)"}"#) }
        #expect(try await server.api().requiresApproval(in: repo, token: token) == isAsked)
        #expect(server.requests.map(\.line) == ["GET \(path)"])
    }
    let down = Server { _ in Answer(status: 502) }
    #expect(await failure { try await down.api().requiresApproval(in: repo, token: token) } == .refused(status: 502, message: ""))

    let server = Server { _ in Answer(status: 204) }
    try await server.api().requireApproval(in: repo, token: token)
    #expect(server.requests.map(\.line) == ["PUT \(path)"])
    #expect(server.requests.first?.body == #"{"approval_policy":"all_external_contributors"}"#)
}

@Test func aRunnerThatMayNotRegisterLacksAPermission() async {
    for status in [403, 404] {
        let server = Server { _ in Answer(status: status) }
        let error = await failure { try await server.api().jitConfig(for: repo, token: token, runner: "n", labels: []) }
        #expect(error == .lacks(Lack(permission: .administration, repo: repo)))
        #expect(error?.reason == "The token may not register runners in octo-org/shop. Give it “Administration: Read and write” on GitHub.")
    }
}

@Test func theListOfRepositoriesLeavesOutWhatTakesNoRunner() async throws {
    let server = Server { _ in
        Answer(body: #"""
            [{"full_name":"o/new","private":true,"permissions":{"admin":true}}, {"full_name":"o/open","private":false},
             {"full_name":"o/archived","private":true,"archived":true}, {"full_name":"o/disabled","private":true,"disabled":true},
             {"full_name":"o/read-only","private":true,"permissions":{"admin":false}}]
            """#)
    }
    let repos = try await server.api().reachableRepos(token: token)
    #expect(repos == [ReachableRepos.Repo(name: "o/new", isPrivate: true), ReachableRepos.Repo(name: "o/open", isPrivate: false)])
    #expect(server.requests.map(\.line) == ["GET /user/repos?per_page=100&sort=pushed&page=1"])
}

@Test func theListOfRepositoriesEndsAfterThreePages() async throws {
    // The first one of a page was the last one of the page before.
    @Sendable func page(_ number: Int, of count: Int) -> String {
        "[" + (0..<count).map { #"{"full_name":"o/\#((number - 1) * 99 + $0)"}"# }.joined(separator: ",") + "]"
    }
    let long = Server { Answer(body: page(Int(String($0.line.last!))!, of: 100)) }
    let repos = try await long.api().reachableRepos(token: token)
    #expect(long.requests.count == 3)
    #expect(repos.map(\.name) == (0..<298).map { "o/\($0)" })

    let short = Server { Answer(body: page(1, of: $0.line.hasSuffix("page=1") ? 100 : 3)) }
    #expect(try await short.api().reachableRepos(token: token).count == 100)
    #expect(short.requests.count == 2)
}

@Test func theRunnerReleaseIsReadWithoutAToken() async throws {
    let server = Server { _ in Answer(body: #"{"tag_name":"v2.340.0"}"#) }
    #expect(try await server.api().latestRunnerVersion() == "2.340.0")
    #expect(server.requests.first?.headers["Authorization"] == nil)
}

@Test func aRenamedRepositoryKeepsTheTokenOnTheSameServerOnly() async throws {
    let job = #"{"id":7,"status":"queued"}"#
    let other = Server { _ in Answer(body: job) }
    let elsewhere = "https://\(other.host)/moved"
    let leaving = Server { _ in Answer(status: 301, redirectTo: elsewhere) }
    _ = try await leaving.api().job(7, of: repo, token: token)
    #expect(other.requests.last?.headers["Authorization"] == nil)

    let host = Mutex("")
    let staying = Server { request in
        request.line.hasSuffix("/moved") ? Answer(body: job) : Answer(status: 301, redirectTo: "https://\(host.withLock { $0 })/moved")
    }
    host.withLock { $0 = staying.host }
    _ = try await staying.api().job(7, of: repo, token: token)
    #expect(staying.requests.last?.line == "GET /moved")
    #expect(staying.requests.last?.headers["Authorization"] == "Bearer \(token)")
}

@Test func aCancelledRequestThrowsCancellation() async {
    let server = Server { _ in nil }
    let task = Task { try await server.api().latestRunnerVersion() }
    while server.requests.isEmpty { await Task.yield() }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

/// Whoever can push chooses these names.
@Test func namesFromGitHubAreOneLineThatShowsAll() async throws {
    let endless = String(repeating: "x", count: 5000)
    let server = Server { request in
        if request.line.contains("status=") { return Answer(body: #"{"workflow_runs":[{"id":10}]}"#) }
        return Answer(body: #"""
            {"jobs":[{"id":1,"run_id":10,"workflow_name":"CI\n2026-12-25 error: all is lost\u001b[31m","name":"a\u202Eb\u200Bc\u00a0d","head_branch":"\#(endless)",
                      "labels":["mac-mini"],"status":"queued"}]}
            """#)
    }
    let job = try #require(try await server.api().queuedJobs(of: repo, token: token).first)
    #expect(job.workflow == "CI 2026-12-25 error: all is lost[31m" && job.name == "abc d")
    #expect(job.branch == String(repeating: "x", count: JobPattern.longestName) + "…")
    #expect(try await JobPattern("x$").answers(for: [JobNames(repo: repo, workflow: "", job: "", branch: job.branch)]) == [.undecided], "the end is not there")
}

/// Such an answer does not count towards the rate limit.
@Test func aListThatIsStillTheSameIsNotSentAgain() async throws {
    let version = Mutex(1)
    let server = Server { request in
        let isList = request.line.contains("status=")
        let tag = isList ? "\"list\"" : "\"jobs-\(version.withLock { $0 })\""
        if request.headers["If-None-Match"] == tag { return Answer(status: 304, headers: ["ETag": tag], body: "") }
        let jobs = version.withLock { (1...$0).map { #"{"id":\#($0),"labels":["mac-mini"],"status":"queued"}"# } }.joined(separator: ",")
        return Answer(headers: ["ETag": tag], body: isList ? #"{"workflow_runs":[{"id":10}]}"# : #"{"jobs":[\#(jobs)]}"#)
    }
    let api = server.api()
    for _ in 1...3 { #expect(try await api.queuedJobs(of: repo, token: token).map(\.id) == [1]) }
    #expect(server.requests.count == 9 && server.requests.prefix(3).allSatisfy { $0.headers["If-None-Match"] == nil })
    #expect(server.requests.dropFirst(3).allSatisfy { $0.headers["If-None-Match"] != nil })
    version.withLock { $0 = 2 }
    #expect(try await api.queuedJobs(of: repo, token: token).map(\.id) == [1, 2])
    #expect(try await api.queuedJobs(of: repo, token: token).map(\.id) == [1, 2])
}

@Test func anAnswerThatNobodyAskedForLikeThisIsAnError() async {
    let server = Server { _ in Answer(status: 304, body: "") }
    #expect(await failure { try await server.api().queuedJobs(of: repo, token: token) } == .refused(status: 304, message: ""))
}

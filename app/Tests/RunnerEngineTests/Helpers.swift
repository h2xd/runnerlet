import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A folder that is gone after the test.
final class TemporaryFolder {
    let url = URL.temporaryDirectory.appending(path: "ghr-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func path(_ name: String) -> String { url.appending(path: name).path(percentEncoded: false) }
}

/// Holds up whoever waits, until it is opened. For one waiter.
struct Gate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    init() { (stream, continuation) = AsyncStream.makeStream() }
    func wait() async { for await _ in stream {} }
    func open() { continuation.finish() }
}

/// Waits for something that another task does.
nonisolated(nonsending) func eventually(_ what: Comment? = nil, _ holds: nonisolated(nonsending) () async throws -> Bool) async throws {
    for _ in 0..<5000 {
        if try await holds() { return }
        try await Task.sleep(for: .milliseconds(1))
    }
    Issue.record(what ?? "it did not happen")
}

extension Guests {
    /// With its keys next to the data of the engine.
    static func made(up paths: EnginePaths, _ door: any RemoteLogin = FakeRemoteLogin()) -> Guests {
        Guests(book: GuestBook(file: paths.data.appending(path: "ssh/authorized_keys"), paths: paths), door: door, name: "Runner Mac")
    }
}

extension Store {
    /// A new database that nobody else sees.
    static func empty() throws -> Store { try Store(path: ":memory:") }

    /// A repository with a token, as `owner/name`.
    @discardableResult
    func addRepo(_ fullName: String = "octocat/hello", tokenID: Int64? = nil, image: Int64 = 1, enabled: Bool = true) throws -> Int64 {
        let parts = fullName.split(separator: "/").map(String.init)
        let token = try tokenID ?? tokens().first?.id ?? addToken(name: "main", at: t0)
        return try addRepo(
            RepoSettings(owner: parts[0], name: parts[1], label: "mac-mini", tokenId: token, imageId: image, enabled: enabled), at: t0)
    }

    /// A job that starts at `start` and, with a conclusion, takes `minutes`.
    @discardableResult
    func addJob(_ githubID: Int64, of repo: Int64, at start: Date = t0, minutes: Double = 1, _ conclusion: Conclusion? = nil) throws -> Int64 {
        let id = try startJob(
            NewJob(
                githubID: githubID, repoID: repo, runID: githubID, workflow: "CI", branch: "main", vm: "gha-\(repo)-\(githubID)-aaaaaa",
                image: "ubuntu"),
            at: start)
        if let conclusion { try finishJob(id, at: start + minutes * 60, conclusion) }
        return id
    }
}

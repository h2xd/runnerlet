import Foundation
import RunnerWire

/// What a new runner needs, in this order, until the first job runs.
public enum SetupStep: Int, CaseIterable, Identifiable, Sendable {
    case token, repo, image, job
    public var id: Self { self }
}

/// How far the setup is.
public struct SetupProgress: Sendable {
    /// The repository that the setup is about: the first one that takes jobs.
    public let repo: Repo?
    /// What its jobs start from.
    public let image: RunnerImage?
    public let done: Set<SetupStep>

    public init(tokens: [Token], repos: [Repo], images: [RunnerImage], now: Snapshot?) {
        let repo = repos.first { repo in repo.settings.enabled && tokens.contains { $0.id == repo.settings.tokenId } } ?? repos.first
        let image = images.first { $0.id == repo?.settings.imageId } ?? images.first
        var done: Set<SetupStep> = []
        if tokens.contains(where: { $0.lastStatus != .rejected }) { done.insert(.token) }
        if let repo, repo.settings.enabled, now?.problems.contains(where: { $0.kind == .repoRefused }) != true { done.insert(.repo) }
        if image?.built == true { done.insert(.image) }
        if now?.recent.contains(where: { $0.result == .success }) == true || (now?.stats.success ?? 0) > 0 { done.insert(.job) }
        (self.repo, self.image, self.done) = (repo, image, done)
    }

    /// The step to do now. Nil when all are done.
    public var next: SetupStep? { SetupStep.allCases.first { !done.contains($0) } }
}

/// A repository as people write it down or copy it.
public struct RepoName: Equatable, Sendable {
    public var owner: String
    public var name: String

    /// Reads "owner/name", the address of any of its pages, and what
    /// `git clone` takes.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for start in ["https://", "http://", "ssh://", "git@", "www.", "github.com/", "github.com:"] where text.hasPrefix(start) {
            text.removeFirst(start.count)
        }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return nil }
        let name = String(parts[1].prefix { !"?#".contains($0) })
        (owner, self.name) = (parts[0], name.hasSuffix(".git") ? String(name.dropLast(4)) : name)
        guard !owner.isEmpty, !self.name.isEmpty, !(owner + self.name).contains(where: \.isWhitespace) else { return nil }
    }
}

/// The pages of GitHub that the app leads to.
public enum GitHubPage {
    /// The form for a new token, with the name, the expiry and the
    /// permissions filled in.
    public static let newToken: URL = {
        var address = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")!
        address.queryItems = [
            URLQueryItem(name: "name", value: "Runnerlet"),
            URLQueryItem(name: "description", value: "Runs GitHub Actions jobs on my own Mac"),
            URLQueryItem(name: "expires_in", value: "90"),
            URLQueryItem(name: "actions", value: "write"),
            URLQueryItem(name: "administration", value: "write"),
        ]
        return address.url!
    }()
    public static let tokens = URL(string: "https://github.com/settings/personal-access-tokens")!
    public static let runsOn = URL(string: "https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job")!
    public static let approvals = URL(string: "https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks")!
    public static let security = URL(string: "https://docs.github.com/en/actions/reference/security/secure-use")!
    public static let releases = page("releases", of: "h2xd/runnerlet")

    /// What is new in a version. One that somebody built has a name that no release has.
    public static func release(_ version: String) -> URL {
        version.contains("-") ? releases : page("releases/tag/v\(version)", of: "h2xd/runnerlet")
    }
    /// Where people talk about the bigger ideas for this app.
    public static let ideas = page("discussions/categories/ideas", of: "h2xd/runnerlet")
    /// The forms in `.github/ISSUE_TEMPLATE`.
    public static let newFeature = form("feature")
    /// The names are the ids of the fields in the form. Nothing is sent before the user does it on GitHub.
    public static func newProblem(version: String, mac: String) -> URL {
        form("bug").appending(queryItems: [URLQueryItem(name: "version", value: version), URLQueryItem(name: "mac", value: mac)])
    }
    private static func form(_ name: String) -> URL {
        page("issues/new", of: "h2xd/runnerlet").appending(queryItems: [URLQueryItem(name: "template", value: "\(name).yml")])
    }

    /// `repo` is "owner/name".
    public static func newWorkflow(in repo: String) -> URL { page("actions/new", of: repo) }
    public static func actions(of repo: String) -> URL { page("actions", of: repo) }
    public static func runners(of repo: String) -> URL { page("settings/actions/runners", of: repo) }
    /// The runs that wait for a runner.
    public static func queue(of repo: String) -> URL { actions(of: repo).appending(queryItems: [URLQueryItem(name: "query", value: "is:queued")]) }
    /// Whose pull requests wait for a maintainer.
    public static func actionSettings(of repo: String) -> URL { page("settings/actions", of: repo) }
    public static func settings(of repo: String) -> URL { page("settings", of: repo) }

    /// `path` is like "octo-org/shop/settings/actions".
    public static func page(at path: String) -> URL { URL(string: "https://github.com")!.appending(path: path) }
    private static func page(_ path: String, of repo: String) -> URL { page(at: "\(repo)/\(path)") }
}

/// What the user pasted as a token. GitHub has the last word, this only finds
/// what is wrong at a glance.
public enum TokenText {
    /// Without the spaces and line breaks that come along when copying.
    public static func cleaned(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    /// Nil when all looks well.
    public static func doubt(_ text: String) -> String? {
        let text = cleaned(text)
        if text.isEmpty || text.hasPrefix("github_pat_") { return nil }
        if text.hasPrefix("ghp_") { return "This is a classic token. It opens all your repositories. A fine-grained one is safer." }
        return "This does not look like a token of GitHub. It starts with “github_pat_”."
    }
}

/// The word behind `runs-on` that sends a job to this Mac.
public enum LabelText {
    /// Keeps what GitHub and the engine take.
    public static func cleaned(_ text: String) -> String {
        String(text.map { $0 == " " ? "-" : $0 }.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }.prefix(64))
    }

    /// Nil when all looks well.
    public static func doubt(_ text: String) -> String? {
        let text = text.lowercased()
        if text == "self-hosted" { return "Every runner of your own has this label. Take one that only this Mac has." }
        guard ["ubuntu-", "macos-", "windows-"].contains(where: text.hasPrefix) else { return nil }
        return "GitHub has runners with a name like this, so jobs could go there instead."
    }
}

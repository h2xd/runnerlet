import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

@Suite struct SetupProgressTests {
    private let good = Token(id: 1, name: "GitHub", lastStatus: .ok, usedBy: [])
    private let refused = Token(id: 1, name: "GitHub", lastStatus: .rejected, usedBy: [])

    @Test func startsWithTheToken() {
        let progress = SetupProgress(tokens: [], repos: [], images: [image()], now: now())
        #expect(progress.next == .token && progress.done.isEmpty)
    }

    @Test func goesFromStepToStep() {
        #expect(SetupProgress(tokens: [good], repos: [], images: [image()], now: now()).next == .repo)
        #expect(SetupProgress(tokens: [good], repos: [repo()], images: [image()], now: now()).next == .image)
        #expect(SetupProgress(tokens: [good], repos: [repo()], images: [image(built: true)], now: now()).next == .job)
        #expect(SetupProgress(tokens: [good], repos: [repo()], images: [image(built: true)], now: now(passed: 1)).next == nil)
    }

    @Test func aRefusedTokenIsNotDone() {
        #expect(SetupProgress(tokens: [refused], repos: [repo()], images: [], now: now()).next == .token)
    }

    @Test func aRepositoryThatGitHubDoesNotFindIsNotDone() {
        let refusal = now(problems: [Problem(.repoRefused, .error, "GitHub finds no repository octo/typo.")])
        #expect(SetupProgress(tokens: [good], repos: [repo()], images: [image(built: true)], now: refusal).next == .repo)
    }

    @Test func aRepositoryThatIsSwitchedOffIsNotDone() {
        #expect(SetupProgress(tokens: [good], repos: [repo(enabled: false)], images: [], now: now()).next == .repo)
    }

    @Test func looksAtTheImageOfTheRepositoryThatTakesJobs() {
        let repos = [repo(1, enabled: false, image: 1), repo(2, image: 2)]
        let progress = SetupProgress(tokens: [good], repos: repos, images: [image(1, built: true), image(2)], now: now())
        #expect(progress.repo?.id == 2 && progress.image?.id == 2)
        #expect(progress.next == .image)
    }

    private func repo(_ id: Int64 = 1, enabled: Bool = true, image: Int64 = 1) -> Repo {
        Repo(id: id, settings: RepoSettings(owner: "octo", name: "web", label: "mac-mini", tokenId: 1, imageId: image, enabled: enabled))
    }

    private func image(_ id: Int64 = 1, built: Bool = false) -> RunnerImage {
        let recipe = ImageRecipe(name: "ubuntu", baseImage: "ubuntu:24.04")
        return RunnerImage(id: id, recipe: recipe, usedBy: [], built: built, builtAt: nil, changed: false, building: false, lastBuildId: nil, lastFailed: false)
    }

    private func now(passed: Int = 0, problems: [Problem] = []) -> Snapshot? {
        guard var now = try? snapshot(Fixture.updateEmpty) else { return nil }
        (now.stats.success, now.problems) = (passed, problems)
        return now
    }
}

@Suite struct RepoNameTests {
    @Test(arguments: [
        "octo/web", " octo/web\n", "https://github.com/octo/web", "http://www.github.com/octo/web/", "github.com/octo/web",
        "https://github.com/octo/web.git", "git@github.com:octo/web.git", "ssh://git@github.com/octo/web.git",
        "https://github.com/octo/web/actions/runs/12", "https://github.com/octo/web?tab=readme", "https://github.com/octo/web#readme",
    ])
    func readsWhatPeopleCopy(text: String) {
        let name = RepoName(text)
        #expect(name?.owner == "octo" && name?.name == "web")
    }

    @Test func keepsDotsInAName() {
        #expect(RepoName("octo/octo.github.io")?.name == "octo.github.io")
    }

    @Test(arguments: ["", "web", "octo/", "/web", "octo/my web", "https://github.com/octo", "https://github.com/"])
    func refusesWhatIsNoRepository(text: String) {
        #expect(RepoName(text) == nil)
    }
}

@Suite struct GitHubPageTests {
    @Test func theFormForATokenIsFilledIn() throws {
        let form = try #require(URLComponents(url: GitHubPage.newToken, resolvingAgainstBaseURL: false))
        let fields = Dictionary(uniqueKeysWithValues: (form.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(form.path == "/settings/personal-access-tokens/new")
        #expect(fields["administration"] == "write" && fields["actions"] == "write" && fields["expires_in"] == "90")
        #expect(fields.count == 5 && (fields["name"]?.count ?? 0) <= 40)
    }

    @Test func leadsToThePagesOfARepository() {
        #expect(GitHubPage.newWorkflow(in: "octo/web").absoluteString == "https://github.com/octo/web/actions/new")
        #expect(GitHubPage.runners(of: "octo/web").absoluteString == "https://github.com/octo/web/settings/actions/runners")
    }

    @Test func fillsInTheFormForAProblem() throws {
        let address = GitHubPage.newProblem(version: "0.1.0", mac: "Apple M4, 16 GB, macOS 26.5")
        let query = try #require(URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(address.path() == "/h2xd/runnerlet/issues/new" && query.map(\.value) == ["bug.yml", "0.1.0", "Apple M4, 16 GB, macOS 26.5"])

        let forms = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../.github/ISSUE_TEMPLATE")
        let form = try String(contentsOf: forms.appending(path: "bug.yml"), encoding: .utf8)
        for field in query.dropFirst() { #expect(form.contains("id: \(field.name)\n"), "The form has no field \(field.name)") }
        #expect(GitHubPage.newFeature.query() == "template=feature.yml")
        #expect(FileManager.default.fileExists(atPath: forms.appending(path: "feature.yml").path))
    }
}

@Suite struct ReleaseTests {
    @Test func leadsToTheNotesOfThisVersion() {
        #expect(GitHubPage.release("0.1.0").path() == "/h2xd/runnerlet/releases/tag/v0.1.0")
        #expect(GitHubPage.release("0.1.0-12251310").path() == "/h2xd/runnerlet/releases")
    }

    /// The number of the next release needs its notes and its picture.
    @Test func everyVersionHasNotesAndAPicture() throws {
        let project = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..")
        let version = try String(contentsOf: project.appending(path: "VERSION"), encoding: .utf8).trimmingCharacters(in: .newlines)
        let notes = try String(contentsOf: project.appending(path: "docs/releases/\(version).md"), encoding: .utf8)
        #expect(notes.hasPrefix("# Runnerlet \(version): ") && notes.contains("](\(version).webp)") && notes.contains("## What is included"))
        #expect(FileManager.default.fileExists(atPath: project.appending(path: "docs/releases/\(version).webp").path))
    }
}

@Suite struct TokenTextTests {
    @Test func dropsWhatComesAlongWhenCopying() {
        #expect(TokenText.cleaned(" github_pat_11A\n B\t") == "github_pat_11AB")
    }

    @Test func doubtsWhatIsNoFineGrainedToken() {
        #expect(TokenText.doubt("") == nil && TokenText.doubt(" github_pat_11A\n") == nil)
        #expect(TokenText.doubt("ghp_abc")?.contains("classic") == true)
        #expect(TokenText.doubt("hunter2")?.contains("github_pat_") == true)
    }
}

@Suite struct LabelTextTests {
    @Test(arguments: [("mac mini", "mac-mini"), ("Büro_2.x!", "Bro_2.x"), ("a/b,c", "abc"), (String(repeating: "x", count: 80), String(repeating: "x", count: 64))])
    func keepsWhatGitHubTakes(typed: String, kept: String) {
        #expect(LabelText.cleaned(typed) == kept)
    }

    @Test(arguments: [("mac-mini", false), ("ubuntu", false), ("Self-Hosted", true), ("ubuntu-latest", true), ("macOS-15", true), ("windows-2025", true)])
    func doubtsALabelThatOthersHave(label: String, isDoubted: Bool) {
        #expect((LabelText.doubt(label) != nil) == isDoubted)
    }
}

@Suite struct FirstWorkflowTests {
    @Test func isTheOneInTheExamples() throws {
        let example = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../examples/smoke.yml")
        #expect(try String(contentsOf: example, encoding: .utf8) == FirstWorkflow.text(label: "mac-mini"))
    }
}

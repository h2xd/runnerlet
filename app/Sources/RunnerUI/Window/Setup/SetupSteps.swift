import RunnerKit
import RunnerWire
import SwiftUI

struct TokenStep: View {
    let setup: SetupContext
    @State private var secret = ""
    @State private var replaces = false
    @State private var showsPermissions = false

    /// The saved token that GitHub took.
    private var good: Token? { setup.tokens.first { $0.lastStatus == .ok } }
    /// The saved one that GitHub did not take yet. The next one replaces it.
    private var unproven: Token? { setup.tokens.first { $0.lastStatus != .ok } }
    private var asks: Bool { good == nil || replaces }
    /// Without a new one, the good token stays.
    private var keeps: Bool { good != nil && secret.isEmpty }

    var body: some View {
        SetupPage(
            setup: setup, icon: .key, title: "Connect to GitHub",
            text: "This Mac asks for jobs with a personal access token. It is a key that opens only the repositories you pick.",
            isReady: keeps || !secret.isEmpty, act: save
        ) {
            if let good, !asks {
                Card {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).foregroundStyle(Color.passed)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("“\(good.name)” works").fontWeight(.medium)
                            Text(good.lifetime).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Button("Replace…") { replaces = true }.buttonStyle(.bordered)
                    }
                }
            } else {
                TokenForm(secret: $secret, isRefused: good == nil && unproven?.lastStatus == .rejected)
            }
            VStack(alignment: .leading, spacing: 10) {
                Button { withAnimation(.smooth(duration: 0.25)) { showsPermissions.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showsPermissions ? 90 : 0))
                        Text("What the token may do, and why")
                    }
                    .font(.subheadline.weight(.medium)).contentShape(.rect)
                }
                .buttonStyle(.plain)
                if showsPermissions { TokenPermissions().padding(.leading, 15) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Rows<EmptyView>.inset)
        }
    }

    private func save() async throws -> SetupOutcome {
        guard asks, !keeps else { return .next }
        let check = try await setup.link.ask((good ?? unproven).map { .replaceToken($0.id, secret: secret) } ?? .addToken(TokenDraft(name: "GitHub", secret: secret)))
        if check.accepted { secret = "" }
        setup.reload()
        return check.accepted ? .next : .problem(Note(text: check.message, isProblem: true, remedy: .tokens))
    }
}

struct RepoStep: View {
    let setup: SetupContext
    @State private var chosen: [String] = []
    @State private var label: String

    init(setup: SetupContext) {
        self.setup = setup
        _label = State(initialValue: setup.repos.last?.settings.label ?? "mac-mini")
    }

    private var token: Token? { setup.tokens.first { $0.lastStatus == .ok } ?? setup.tokens.first }
    private var refused: [Problem] { setup.link.snapshot?.problems.filter { $0.kind == .repoRefused } ?? [] }

    var body: some View {
        SetupPage(
            setup: setup, icon: .repo, title: "Choose repositories",
            text: "This Mac takes jobs only from these.",
            isReady: chosen.isEmpty ? !setup.repos.isEmpty && refused.isEmpty : !label.isEmpty, act: save
        ) {
            if let token {
                let lost = setup.repos.filter { repo in refused.contains { $0.about == repo.id } }
                RepoPicker(link: setup.link, token: token.id, added: setup.repos.map(\.fullName), refused: lost.map(\.fullName), remove: remove, chosen: $chosen, height: 262)
            }
            if setup.repos.isEmpty || !chosen.isEmpty { Card { LabelField(label: $label) } }
        }
    }

    private func save() async throws -> SetupOutcome {
        guard let token, let image = setup.images.first else { return .next }
        for name in chosen {
            guard let parts = RepoName(name) else { continue }
            _ = try await setup.link.ask(.addRepo(RepoSettings(owner: parts.owner, name: parts.name, label: label, tokenId: token.id, imageId: image.id)))
            chosen.removeAll { $0 == name }
        }
        setup.reload()
        // The repositories are saved, so a slow answer of GitHub is no reason
        // to wait. A problem shows up on the Overview then.
        let question = Task { await setup.link.result(of: .checkToken(token.id)) }
        let limit = later(.seconds(4)) { question.cancel() }
        defer { limit.cancel() }
        guard case .success(let check) = await question.value, !check.accepted else { return .next }
        return .problem(Note(text: check.message, isProblem: true, remedy: .tokens))
    }

    private func remove(_ name: String) async throws {
        guard let id = setup.repos.first(where: { $0.fullName == name })?.id else { return }
        _ = try await setup.link.ask(.deleteRepo(id))
        setup.reload()
    }
}

struct ImageStep: View {
    let setup: SetupContext
    @State private var shownLog: ShownLog?
    /// How the last click on Stop went. The button is gone by then.
    @State private var note: Note?

    private var isWaiting: Bool { setup.progress.image.map { !$0.building && (!$0.built || $0.lastFailed) } ?? false }

    var body: some View {
        let (link, image) = (setup.link, setup.progress.image)
        SetupPage(
            setup: setup, icon: .images, title: "Build the image",
            text: "Each job gets a small Linux VM of its own. An image is what the VM starts from.",
            primary: isWaiting ? image?.lastFailed == true ? "Try Again" : "Build Image" : "Continue",
            isReady: !isWaiting || setup.model.hasContainerTool, act: act
        ) {
            if setup.model.showsTool { MissingToolCard(model: setup.model) }
            ForEach(link.snapshot?.problems.filter { $0.kind == .containerDown } ?? []) { problem in Card { ToDoRow(toDo: .solve(problem), link: link, model: setup.model) } }
            if let image {
                Card {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            ImageSign(image: image).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(image.recipe.name).fontWeight(.medium)
                                Text(words(image)).font(.subheadline).foregroundStyle(image.lastFailed && !image.building ? Color.failed : .secondary)
                            }
                            Spacer(minLength: 12)
                            if image.building || image.lastFailed, let build = image.lastBuildId {
                                Button("Show Log") { shownLog = ShownLog(id: build, image: image.recipe.name) }.buttonStyle(.bordered)
                            }
                            if image.building { StopBuildButton(link: link) { note = $0 }.buttonStyle(.bordered) }
                        }
                        if image.building { ProgressView().progressViewStyle(.linear).controlSize(.small).padding(.top, 10) }
                        HStack(spacing: 6) {
                            ForEach([image.recipe.baseImage, "git", "curl", "jq", "unzip", "GitHub’s runner"] + image.recipe.extraPackages.prefix(3), id: \.self) { part in
                                Text(part).font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 3).background(.fill.tertiary, in: .capsule)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary).padding(.top, 12)
                    }
                }
            }
            if let note { Card { NoteRow(note: note) } }
            VStack(alignment: .leading, spacing: 8) {
                fact("clock.fill", "The first build takes a few minutes. You can go on in the meantime.")
                fact("arrow.clockwise", "The app builds it again every week, so that it stays up to date.")
                fact("plus.square.on.square", "Need Node.js, Python or other tools? Add more images later. Each repository can have its own.")
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Rows<EmptyView>.inset)
        }
        .sheet(item: $shownLog) { LogSheet(link: link, shown: $0) }
    }

    private func fact(_ symbol: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 16).accessibilityHidden(true)
            Text(words).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).foregroundStyle(.secondary)
    }

    private func act() async throws -> SetupOutcome {
        note = nil
        guard isWaiting, let image = setup.progress.image else { return .next }
        _ = try await setup.link.ask(.build(image: image.id))
        return .stay
    }

    private func words(_ image: RunnerImage) -> String {
        if image.building { return "Building…" }
        if image.lastFailed { return "The build failed. The log says why." }
        return image.built ? "Ready\(image.builtAt.map { ", built \(Format.ago($0))" } ?? "")" : "Not built yet"
    }
}

struct JobStep: View {
    let setup: SetupContext
    @State private var run = RunSettings()
    @State private var isCopied = false

    var body: some View {
        let label = setup.progress.repo?.settings.label ?? "mac-mini"
        SetupPage(
            setup: setup, icon: .job, title: "Run a first job",
            text: "A workflow is a file in the repository. It says what to do, and its line “runs-on” says where.",
            isQuiet: isWaiting
        ) {
            Rows(indent: 34) {
                NumberedRow(1, "Copy the workflow", "Or hand the prompt to your coding agent, and it does the rest.") { } below: {
                    HStack(spacing: 10) {
                        SnippetCard(snippet: .workflow(label: label), height: 78) { isCopied = true }
                        SnippetCard(snippet: .prompt(AgentPrompt(repo: setup.progress.repo?.fullName, label: label, otherImages: others, run: run)), height: 78)
                    }
                }
                NumberedRow(2, "Paste it on GitHub", "Choose “set up a workflow yourself”, replace all text and press “Commit changes”.") {
                    if let repo = setup.progress.repo {
                        let link = Link(destination: GitHubPage.newWorkflow(in: repo.fullName)) { Label("Open GitHub", systemImage: "arrow.up.right").labelStyle(TrailingIcon()) }
                        if isCopied { link.buttonStyle(.borderedProminent) } else { link.buttonStyle(.bordered) }
                    }
                }
                state.rowRoom(10)
            }
        }
        .task { if let saved = try? await setup.link.ask(.runSettings) { run = saved } }
    }

    private var isWaiting: Bool { setup.link.snapshot.map { $0.running.isEmpty && $0.recent.isEmpty } ?? true }

    private var others: [String] {
        setup.images.filter { $0.built && $0.id != setup.progress.image?.id }.map(\.recipe.name)
    }

    /// A problem that no job gets past, so that nobody waits for one.
    private var blocker: ToDo? {
        setup.link.toDos(setup.model.settings.value).first { toDo in if case .solve = toDo { toDo.isUrgent } else { false } }
    }

    @ViewBuilder private var state: some View {
        let now = setup.link.snapshot
        if let running = now?.running.first {
            row("\(running.workflow) runs now.", running.jobId) { ResultIcon(result: .running) }
        } else if let last = now?.recent.first {
            row(last.result == .success ? "\(last.workflow) passed. All is well." : "\(last.workflow) did not pass. Its steps say why.", last.id) { ResultIcon(result: last.result) }
        } else if let toDo = blocker {
            ToDoRow(toDo: toDo, link: setup.link, model: setup.model)
        } else {
            row(setup.progress.done.contains(.image) ? "Waiting for the first job…" : "The job waits until the image is built.", nil) { ProgressView().controlSize(.small) }
        }
    }

    private func row(_ words: String, _ job: Job.ID?, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 12) {
            icon().font(.system(size: 16)).frame(width: 22)
            Text(words)
            Spacer(minLength: 12)
            if let job {
                Button("Show Job") {
                    setup.close()
                    setup.model.go(Place(.jobs, job: job))
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(minHeight: 24)
    }
}

extension Token {
    /// "Valid until 23 Mar 2027"
    var lifetime: String {
        guard let expiresAt else { return "Never expires" }
        let day = expiresAt.formatted(.dateTime.day().month(.abbreviated).year().locale(Format.locale))
        return expiresAt < .now ? "Expired on \(day)" : "Valid until \(day)"
    }
}

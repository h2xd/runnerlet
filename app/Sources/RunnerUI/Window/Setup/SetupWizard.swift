import RunnerKit
import RunnerWire
import SwiftUI

/// Leads from an empty runner to its first job, one step at a time.
struct SetupWizard: View {
    static let size = CGSize(width: 640, height: 624)

    let link: MachineLink
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Counts the saves, so that the lists load again.
    @State private var version = 0

    var body: some View {
        let close = WayOut(title: "Close") { dismiss() }
        FromRunner(link: link, call: .tokens, topics: [.problems], version: version, isPage: true, wayOut: close) { tokens in
            FromRunner(link: link, call: .images, topics: [.build, .state], isPage: true, wayOut: close) { images in
                FromRunner(link: link, call: .repos, topics: [.state], version: version, isPage: true, wayOut: close) { repos in
                    Stages(link: link, model: model, tokens: tokens.tokens, repos: repos.repos, images: images.images, reload: { version += 1 }, close: { dismiss() })
                }
            }
        }
        .covered(by: link, model: model) { dismiss() }
        .frame(width: Self.size.width, height: Self.size.height)
        .buttonBorderShape(.capsule)
    }
}

extension View {
    /// Says what is wrong while the runner is out of reach. The view stays
    /// below it, with all that the user typed.
    func covered(by link: MachineLink, model: AppModel, close: @escaping () -> Void) -> some View {
        opacity(link.isOnline ? 1 : 0).disabled(!link.isOnline).accessibilityHidden(!link.isOnline)
            .overlay { if !link.isOnline { NoRunner(link: link, model: model, close: close) } }
    }
}

/// The runner starts, or it is gone.
private struct NoRunner: View {
    let link: MachineLink
    let model: AppModel
    let close: () -> Void

    var body: some View {
        if let failure = link.failure {
            let outage = Outage(failure, of: link, engine: model.engine)
            EmptyPage(title: outage.title, detail: outage.detail) {
                IconTile(icon: .mac, color: .attention, size: 56)
            } actions: {
                Button("Close", role: .cancel, action: close).keyboardShortcut(.cancelAction)
                OutageActions(failure: failure, link: link, model: model)
            }
        } else {
            EmptyPage(title: "One moment", detail: "The runner on this Mac starts.") { ProgressView() } actions: {
                Button("Close", role: .cancel, action: close).keyboardShortcut(.cancelAction)
            }
        }
    }
}

/// The pages of the wizard: a greeting, the steps, and what comes after them.
enum SetupStage: Int, Hashable, Sendable {
    case start, token, repo, image, job, end

    init(_ step: SetupStep) { self = SetupStage(rawValue: step.rawValue + 1)! }
    var step: SetupStep? { SetupStep(rawValue: rawValue - 1) }
    var next: SetupStage { SetupStage(rawValue: rawValue + 1) ?? .end }
    var previous: SetupStage { SetupStage(rawValue: rawValue - 1) ?? .start }
}

/// What every page of the wizard knows.
struct SetupContext {
    let link: MachineLink
    let model: AppModel
    let tokens: [Token]
    let repos: [Repo]
    let images: [RunnerImage]
    let progress: SetupProgress
    let stage: SetupStage
    let reload: () -> Void
    let go: (SetupStage) -> Void
    let close: () -> Void
}

private struct Stages: View {
    let link: MachineLink
    let model: AppModel
    let tokens: [Token]
    let repos: [Repo]
    let images: [RunnerImage]
    let reload: () -> Void
    let close: () -> Void
    @State private var stage: SetupStage
    @State private var goesBack = false

    init(link: MachineLink, model: AppModel, tokens: [Token], repos: [Repo], images: [RunnerImage], reload: @escaping () -> Void, close: @escaping () -> Void) {
        (self.link, self.model, self.tokens, self.repos, self.images, self.reload, self.close) = (link, model, tokens, repos, images, reload, close)
        let next = SetupProgress(tokens: tokens, repos: repos, images: images, now: link.snapshot).next
        _stage = State(initialValue: tokens.isEmpty && repos.isEmpty ? .start : next.map(SetupStage.init) ?? .end)
    }

    var body: some View {
        let progress = SetupProgress(tokens: tokens, repos: repos, images: images, now: link.snapshot)
        let context = SetupContext(link: link, model: model, tokens: tokens, repos: repos, images: images, progress: progress, stage: stage, reload: reload, go: go, close: close)
        VStack(spacing: 0) {
            if stage != .start, stage != .end {
                StepBar(done: progress.done, now: stage.step) { go(SetupStage($0)) }
                    .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 4)
            }
            Group {
                switch stage {
                case .start: StartPage(setup: context)
                case .token: TokenStep(setup: context)
                case .repo: RepoStep(setup: context)
                case .image: ImageStep(setup: context)
                case .job: JobStep(setup: context)
                case .end: EndPage(setup: context)
                }
            }
            .id(stage)
            .transition(.asymmetric(
                insertion: .move(edge: goesBack ? .leading : .trailing).combined(with: .opacity),
                removal: .move(edge: goesBack ? .trailing : .leading).combined(with: .opacity)))
        }
        .clipped()
    }

    private func go(_ next: SetupStage) {
        goesBack = next.rawValue < stage.rawValue
        withAnimation(.smooth(duration: 0.32)) { stage = next }
    }
}

/// Where the user is, and how much is left. A click goes back to a step.
private struct StepBar: View {
    var done: Set<SetupStep>
    var now: SetupStep?
    var go: (SetupStep) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SetupStep.allCases) { step in
                if step != .token {
                    Capsule().fill(isReached(step) ? AnyShapeStyle(Color.passed.opacity(0.6)) : AnyShapeStyle(.quaternary)).frame(height: 2).frame(maxWidth: .infinity)
                }
                Button { if canGo(to: step) { go(step) } } label: { sign(step) }
                    .buttonStyle(.plain).allowsHitTesting(canGo(to: step))
                    .accessibilityLabel("Step \(step.rawValue + 1) of 4, \(step.word), \(done.contains(step) ? "done" : step == now ? "now" : "later")")
            }
        }
        .animation(.smooth, value: done)
    }

    private func sign(_ step: SetupStep) -> some View {
        let (isDone, isNow) = (done.contains(step), step == now)
        return HStack(spacing: 7) {
            ZStack {
                if isDone { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) } else { Text("\(step.rawValue + 1)").font(.system(size: 11, weight: .bold, design: .rounded)) }
            }
            .foregroundStyle(isDone || isNow ? Color.sign : .secondary)
            .frame(width: 22, height: 22)
            .background(isDone ? AnyShapeStyle(Color.passed) : isNow ? AnyShapeStyle(Color.running) : AnyShapeStyle(.fill.secondary), in: .circle)
            Text(step.word).font(.subheadline.weight(isNow ? .semibold : .regular)).foregroundStyle(isNow ? .primary : .secondary)
        }
        .fixedSize().contentShape(.rect)
    }

    private func isReached(_ step: SetupStep) -> Bool { SetupStep.allCases.filter { $0.rawValue < step.rawValue }.allSatisfy(done.contains) }
    private func canGo(to step: SetupStep) -> Bool { step != now && (done.contains(step) || isReached(step)) }
}

private extension SetupStep {
    var word: String {
        switch self {
        case .token: "Token"
        case .repo: "Repository"
        case .image: "Image"
        case .job: "First job"
        }
    }
}

// MARK: The frame of a page

/// What the main button of a page led to.
enum SetupOutcome {
    case next, stay, problem(Note)
}

/// One page: a picture, what it is about, the content, and the way on.
struct SetupPage<Content: View>: View {
    let setup: SetupContext
    var icon: Icon
    var color = Color.running
    var title: String
    var text: String
    var primary = "Continue"
    var isReady = true
    /// While something else on the page comes first.
    var isQuiet = false
    var act: () async throws -> SetupOutcome = { .next }
    @ViewBuilder var content: Content
    @State private var isWorking = false
    @State private var problem: Note?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        if setup.stage == .start {
                            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).padding(.bottom, 4).accessibilityHidden(true)
                        } else {
                            IconTile(icon: icon, color: color, size: 52).padding(.bottom, 8)
                        }
                        Text(title).font(.title2.weight(.semibold))
                        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440)
                    }
                    content
                }
                .padding(.horizontal, 28).padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            if let problem {
                ProblemBox(problem).padding(.horizontal, 28).padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Divider()
            footer
        }
        .animation(.smooth(duration: 0.25), value: problem)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if setup.stage != .end { Button("Finish Later", role: .cancel, action: setup.close).keyboardShortcut(.cancelAction) }
            Spacer()
            if isWorking { ProgressView().controlSize(.small).padding(.trailing, 4) }
            if setup.stage != .start, setup.stage != .end { Button("Back") { setup.go(setup.stage.previous) }.disabled(isWorking) }
            let goesOn = Button(primary, action: run).disabled(!isReady || isWorking)
            if isQuiet { goesOn } else { goesOn.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
        }
        .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func run() {
        isWorking = true
        Task {
            do {
                problem = nil
                switch try await act() {
                case .next: if setup.stage == .end { setup.close() } else { setup.go(setup.stage.next) }
                case .stay: break
                case .problem(let note): problem = note
                }
            } catch { problem = Note(error) }
            isWorking = false
        }
    }
}

/// Which step of several this is.
struct StepNumber: View {
    private let number: Int

    init(_ number: Int) { self.number = number }

    var body: some View {
        Text("\(number)").font(.system(size: 11, weight: .bold, design: .rounded))
            .frame(width: 22, height: 22).background(.fill.secondary, in: .circle)
    }
}

/// One thing to do, with its control at the end or below.
struct NumberedRow<Control: View, Below: View>: View {
    var number: Int
    var title: String
    var detail: String
    @ViewBuilder var control: Control
    @ViewBuilder var below: Below

    init(_ number: Int, _ title: String, _ detail: String, @ViewBuilder control: () -> Control = { EmptyView() }, @ViewBuilder below: () -> Below = { EmptyView() }) {
        (self.number, self.title, self.detail, self.control, self.below) = (number, title, detail, control(), below())
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StepNumber(number)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).fontWeight(.medium)
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if Control.self != EmptyView.self {
                        Spacer(minLength: 8)
                        control.fixedSize()
                    }
                }
                .padding(.top, 2)
                below
            }
        }
        .rowRoom(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The first page and the last one

private struct StartPage: View {
    let setup: SetupContext

    var body: some View {
        SetupPage(
            setup: setup, icon: .mac, title: "Set up this Mac",
            text: "Four steps to the first job. All you need is a repository on GitHub.", primary: "Get Started"
        ) {
            Rows(indent: 40) {
                row(.key, "Connect to GitHub", "A token lets this Mac ask for jobs.")
                row(.repo, "Choose repositories", "Only their jobs run here.")
                row(.images, "Build the image", "A small Linux that each job starts from.")
                row(.job, "Run a first job", "A tiny workflow shows that all is well.")
            }
            PublicNote()
        }
    }

    private func row(_ icon: Icon, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            IconTile(icon: icon, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .rowRoom(11)
        .accessibilityElement(children: .combine)
    }
}

private struct EndPage: View {
    let setup: SetupContext

    var body: some View {
        let isDone = setup.progress.next == nil
        let repo = setup.progress.repo
        SetupPage(
            setup: setup, icon: .done, color: .passed, title: isDone ? "All set" : "This Mac is ready",
            text: isDone ? "The first job passed. From now on, jobs with this label run here on their own." : "The first job shows up on the Overview as soon as GitHub sends it.",
            primary: "Done"
        ) {
            if let label = repo?.settings.label { SnippetButton(title: "runs-on: \(label)", snippet: .runsOn(label)).buttonStyle(.bordered).controlSize(.large) }
            GitHubLinks(repo: repo?.fullName)
        }
    }
}

/// The pages of GitHub that a user needs later, and what each is for.
struct GitHubLinks: View {
    /// "owner/name"
    var repo: String?

    var body: some View {
        Titled("Useful pages on GitHub") {
            Rows(indent: 32) {
                LinkRow(icon: .key, title: "Your tokens", detail: "Renew a token, delete it, or let it reach more repositories.", url: GitHubPage.tokens)
                if let repo {
                    LinkRow(icon: .job, title: "Actions of \(repo.repoName)", detail: "Every run with its log. Start a workflow by hand here.", url: GitHubPage.actions(of: repo))
                    LinkRow(icon: .mac, title: "Runners of \(repo.repoName)", detail: "This Mac is in the list only while a job runs.", url: GitHubPage.runners(of: repo))
                }
                LinkRow(icon: .info, title: "How to pick a runner", detail: "All that “runs-on” can do in a workflow.", url: GitHubPage.runsOn)
            }
        }
    }
}

extension Repo {
    var fullName: String { "\(settings.owner)/\(settings.name)" }
}

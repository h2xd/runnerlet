import RunnerKit
import RunnerWire
import SwiftUI

// What only the user can do. The Overview, the panel and the menu bar item
// all show it, each with the button that does it.

extension ToDo {
    /// What to do. The detail says why.
    var title: String {
        switch self {
        case .setUp(let need): need.task
        case .solve(let problem):
            switch problem.kind {
            case .tokenRejected: "Replace a token"
            case .tokenExpiring: "Renew a token"
            case .tokenOld: "Rotate a token"
            case .tokenLocked: "Allow the runner to read its tokens"
            case .tokenMissing: "Enter a token again"
            case .repoRefused: "Check a repository"
            case .repoPublic: "Decide about pull requests from outside"
            case .buildFailed: "Look at a failed build"
            case .imageMissing: "Build an image"
            case .imageOld: "Rebuild an image"
            case .imageUnknown: "Add an image"
            case .containerMissing: "Install Apple’s container tool"
            case .containerDown: "Start Apple’s container service"
            case .containerUnknown: "Use another version of Apple’s container tool"
            case .startFailed: "Find out why jobs do not start"
            case .forkInLine: "Cancel a job from a fork"
            case .jobsBehind: "Give some jobs a label of their own"
            case .patternSlow: "Make a pattern simpler"
            case .workerStuck: "Look at a job that may be frozen"
            case .vmStops: "Find out why a VM stops"
            case .checkFailed, .githubDown, .githubWait, .offline, .other: "Look at this"
            }
        case .deleteOldTokens: "Delete old token files"
        }
    }

    var detail: String {
        switch self {
        case .setUp(let need): need.detail
        case .solve(let problem): problem.text
        case .deleteOldTokens: "The older version kept its tokens in plain files. Other apps can read them, and this app does not need them."
        }
    }

    var icon: Icon {
        switch self {
        case .setUp(let need): need == .token ? .key : need.page.icon
        case .solve(let problem): problem.kind.icon
        case .deleteOldTokens: .file
        }
    }

    var color: Color {
        switch self {
        case .setUp: .running
        case .solve(let problem): problem.level == .error ? .failed : isChoice ? .running : .attention
        case .deleteOldTokens: .attention
        }
    }
}

extension Problem.Kind {
    /// The thing that it is about.
    var icon: Icon {
        switch self {
        case .tokenRejected, .tokenExpiring, .tokenOld, .tokenMissing: .key
        case .tokenLocked: .lock
        case .repoRefused: .repo
        case .repoPublic, .githubDown, .offline: .globe
        case .githubWait: .clock
        case .buildFailed, .imageOld, .imageMissing, .imageUnknown: .images
        case .containerMissing, .containerUnknown: .install
        case .containerDown: .power
        case .workerStuck, .jobsBehind, .forkInLine: .job
        case .patternSlow: .limits
        case .startFailed, .vmStops, .checkFailed, .other: .warning
        }
    }
}

/// One thing to do, with the button that does it.
struct ToDoRow: View {
    let toDo: ToDo
    let link: MachineLink
    let model: AppModel
    /// For the panel, with the button below the words.
    var isSmall = false
    /// Whether its button is the one that stands out.
    var isFirst = false

    private var isHere: Bool { link.machine.route == .thisMac }

    var body: some View {
        HStack(alignment: isSmall ? .top : .center, spacing: isSmall ? 10 : 12) {
            IconTile(icon: toDo.icon, color: toDo.color, size: isSmall ? 26 : 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(toDo.title).font(isSmall ? .system(size: 12, weight: .semibold) : .body.weight(.medium))
                Text(isHere ? toDo.detail : "\(toDo.detail) Do this on \(link.name).").font(isSmall ? .system(size: 11) : .subheadline)
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if isSmall { buttons.controlSize(.small).padding(.top, 5) }
            }
            if !isSmall {
                Spacer(minLength: 12)
                buttons
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var buttons: some View {
        if isFirst { action.buttonStyle(.borderedProminent).fixedSize() } else { action.buttonStyle(.bordered).fixedSize() }
    }

    @ViewBuilder private var action: some View {
        switch toDo {
        case .solve(let problem): Solution(problem: problem, link: link, model: model)
        case .setUp(let need):
            if isHere, link.snapshot?.isNew == true {
                Button("Continue Setup…") { model.open(Place(.overview), on: link, for: .setUp) }
            } else if isHere {
                Button(need.action) { model.open(Place(need.page), on: link) }
            }
        case .deleteOldTokens(let folder): OldTokensButton(folder: folder, model: model)
        }
    }
}

/// Deletes the plain token files of the version before the app, after a
/// question.
private struct OldTokensButton: View {
    let folder: URL
    let model: AppModel
    @State private var asks = false
    @State private var isWorking = false
    @State private var problem: Note?

    var body: some View {
        Button("Delete…") { asks = true }.disabled(isWorking)
            .confirmationDialog("Delete the token files of the older version?", isPresented: $asks) {
                Button("Delete Files", role: .destructive) {
                    isWorking = true
                    Task {
                        do { try await model.deleteOldTokens(in: folder) } catch { problem = Note(error) }
                        isWorking = false
                    }
                }
            } message: {
                Text("They are in “\(folder.path)”. The older version cannot run again without them. The tokens still work on GitHub.")
            }
            .tells($problem)
    }
}

/// The button that solves a problem.
struct Solution: View {
    let problem: Problem
    let link: MachineLink
    let model: AppModel

    var body: some View {
        switch problem.kind {
        case .workerStuck: Button("Show Job") { model.open(Place(.jobs, job: problem.about), on: link) }
        case .githubDown: Link("GitHub Status", destination: URL(string: "https://www.githubstatus.com")!)
        case .offline where link.machine.route == .thisMac:
            Link("Network Settings", destination: URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
        // The settings of another Mac are not in reach.
        case _ where link.machine.route != .thisMac: EmptyView()
        case .tokenRejected, .tokenExpiring, .tokenOld, .tokenMissing:
            Button(problem.kind == .tokenMissing ? "Enter It…" : problem.kind == .tokenRejected ? "Replace…" : "Renew…") {
                model.open(Place(.repos), on: link, for: problem.about.map(Errand.renewToken))
            }
        case .tokenLocked:
            ActionButton(title: "Allow…") { Note(try await link.ask(.unlockTokens)) }
                .help("macOS asks for the password of your Mac, once for each token. Choose “Allow”.")
        case .repoRefused: button("Check…", .repos)
        case .repoPublic:
            if let repo = problem.about {
                HStack(spacing: 8) {
                    ActionButton(title: "Require Approval") { Note(try await link.ask(.requireApproval(in: repo))) }
                        .help("GitHub then asks a maintainer before a pull request from outside runs.")
                    ActionButton(title: "Dismiss") {
                        _ = try await link.ask(.acceptPublic(repo))
                        return nil
                    }
                    .buttonStyle(.bordered).help("Pull requests from forks stay on GitHub. You can change this under Repositories.")
                }
            }
        case .buildFailed: button("Show Build", .images)
        case .imageOld: build("Rebuild")
        case .imageMissing: build("Build")
        case .vmStops:
            HStack(spacing: 8) {
                build("Rebuild Image")
                OpenLogButton().buttonStyle(.bordered)
            }
        case .imageUnknown: button("Add Image…", .images)
        case .containerMissing: InstallTool(model: model)
        case .containerDown:
            ActionButton(title: "Start It") {
                try await ContainerTool.start()
                return Note("The container service is on. Jobs start in a moment.")
            }
        case .containerUnknown:
            HStack(spacing: 8) {
                Link("Look for an Update", destination: GitHubPage.releases)
                Link("Get \(AppleTool.version)", destination: ContainerTool.download).buttonStyle(.bordered)
                    .help("The version of Apple’s container tool that Runnerlet was made with.")
            }
        case .forkInLine: queueLink
        case .jobsBehind:
            HStack(spacing: 8) {
                queueLink
                button("Change Pattern", .limits).buttonStyle(.bordered)
            }
        case .patternSlow: button("Change Pattern", .limits)
        case .githubWait: button("Ask Less Often", .limits).help("How often this Mac looks for new jobs.")
        case .startFailed, .checkFailed: OpenLogButton()
        case .other, .offline: EmptyView()
        }
    }

    @ViewBuilder private func build(_ title: String) -> some View {
        if let id = problem.about {
            ActionButton(title: title) {
                _ = try await link.ask(.build(image: id))
                return Note("The build has started. It takes a few minutes.")
            }
        } else {
            button("\(title)…", .images)
        }
    }

    @ViewBuilder private var queueLink: some View {
        if let repo = link.snapshot?.repos.first(where: { $0.id == problem.about })?.name {
            Link("Show on GitHub", destination: GitHubPage.queue(of: repo)).help("The jobs of this repository that wait.")
        }
    }

    private func button(_ title: String, _ page: Page) -> some View {
        Button(title) { model.open(Place(page), on: link) }
    }
}

/// The number of things to do.
struct CountBadge: View {
    var count: Int
    var color = Color.attention
    @Environment(\.backgroundProminence) private var background

    var body: some View {
        // On the blue of a chosen row, orange loses its color.
        let isOnBlue = background == .increased
        Text("\(count)").font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(isOnBlue ? color : .sign)
            .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18).background(isOnBlue ? .white : color, in: .capsule)
            .contentTransition(.numericText())
    }
}

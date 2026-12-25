import AppKit
import RunnerKit
import RunnerWire
import SwiftUI

// What the app says when there is nothing to show or something is wrong.
// Each notice brings the button that goes on from there.

/// A picture, what is going on, and what to do about it.
struct Notice<Picture: View, Actions: View>: View {
    var title: String
    var detail: String
    /// For the panel, with the buttons below the words.
    var isSmall = false
    @ViewBuilder var picture: Picture
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: isSmall ? 12 : 14) {
            picture
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(isSmall ? .system(size: 12, weight: .semibold) : .headline)
                Text(detail).font(isSmall ? .system(size: 11) : .subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if isSmall { buttons.buttonStyle(.bordered).controlSize(.small).padding(.top, 6) }
            }
            if !isSmall {
                Spacer(minLength: 12)
                buttons
            }
        }
    }

    /// Takes no room when there are none.
    private var buttons: some View {
        Group(subviews: actions) { all in
            if !all.isEmpty { HStack(spacing: 8) { all } }
        }
    }
}

/// The middle of a page with nothing on it.
struct EmptyPage<Picture: View, Actions: View>: View {
    var title: String
    var detail: String
    @ViewBuilder var picture: Picture
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 6) {
            picture.padding(.bottom, 12)
            Text(title).font(.title2.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 8) { actions }.buttonStyle(.bordered).controlSize(.large).padding(.top, 12)
        }
        .frame(maxWidth: 420).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Nothing runs

/// What comes next while no job runs. The header of the panel and of the
/// sidebar already says the state, so this does not repeat it.
struct Resting: View {
    private enum Reason { case switchedOff, building, firstJob }

    private let reason: Reason
    private let label: String?
    private let link: MachineLink
    private let model: AppModel
    private let isSmall: Bool

    /// Nil when nothing has to happen before the next job, or when something
    /// else already says it.
    init?(_ now: Snapshot, link: MachineLink, model: AppModel, isSmall: Bool = false) {
        switch now.activity {
        case .needs(.switch): reason = .switchedOff
        case .building: reason = .building
        case .resting where now.isNew: reason = .firstJob
        case .resting, .needs, .working, .stopping, .paused, .blocked: return nil
        }
        (label, self.link, self.model, self.isSmall) = (now.label, link, model, isSmall)
    }

    private var isHere: Bool { link.machine.route == .thisMac }

    var body: some View {
        switch reason {
        case .switchedOff:
            let need = Snapshot.Need.switch
            Notice(title: need.task, detail: isHere ? need.detail : "\(need.detail) Do this on \(link.name).", isSmall: isSmall) {
                IconTile(icon: need.page.icon, color: .attention, size: isSmall ? 30 : 38)
            } actions: {
                if isHere { Button(need.action) { model.open(Place(need.page), on: link) }.buttonStyle(.borderedProminent) }
            }
        case .building:
            Notice(title: "New jobs wait", detail: "They start when the image is done. This takes a few minutes.", isSmall: isSmall) {
                IconTile(icon: .images, size: isSmall ? 30 : 38)
            } actions: {
                if isHere { Button("Show Build") { model.open(Place(.images), on: link) }.buttonStyle(.bordered) }
            }
        case .firstJob:
            Notice(title: "Start with a small workflow", detail: isHere ? "It shows that all is well." : "It needs the label of that Mac.", isSmall: isSmall) {
                IconTile(icon: .job, size: isSmall ? 30 : 38)
            } actions: {
                if isHere {
                    Button("Run a First Job…") { model.open(Place(.overview), on: link, for: .setUp) }.buttonStyle(.borderedProminent)
                } else if let label {
                    CopyButton(text: "runs-on: \(label)", title: "runs-on: \(label)").buttonStyle(.bordered)
                }
            }
        }
    }
}

extension Snapshot.Need {
    var title: String {
        switch self {
        case .repo: "No repository yet"
        case .switch: "Every repository is off"
        case .token: "No token for GitHub"
        case .image: "No runner image yet"
        }
    }

    /// What to do about it.
    var task: String {
        switch self {
        case .repo: "Add a repository"
        case .switch: "Switch a repository on"
        case .token: "Pick a token for GitHub"
        case .image: "Build the runner image"
        }
    }

    var detail: String {
        switch self {
        case .repo: "Add a GitHub token and a repository, so that this Mac can take jobs."
        case .switch: "This Mac takes no jobs until you switch one on."
        case .token: "Your repositories need one, so that this Mac can ask for their jobs."
        case .image: "Jobs start from an image with everything they need. Building it takes a few minutes."
        }
    }

    var page: Page { self == .image ? .images : .repos }

    var action: String {
        switch self {
        case .repo: "Add One"
        case .switch: "Switch On…"
        case .token: "Pick a Token…"
        case .image: "Build It"
        }
    }
}

// MARK: Problems of a runner

/// A problem that goes away on its own. What the user has to do is a `ToDoRow`.
struct ProblemRow: View {
    let problem: Problem
    let link: MachineLink
    let model: AppModel
    /// For the panel, with the button below the words.
    var isSmall = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: problem.level == .error ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(problem.level == .error ? Color.failed : .attention)
                .accessibilityLabel(problem.level == .error ? "Error" : "Warning")
            VStack(alignment: .leading, spacing: 6) {
                Text(problem.text).fixedSize(horizontal: false, vertical: true)
                if isSmall { styledSolution }
            }
            if !isSmall {
                Spacer(minLength: 8)
                styledSolution
            }
        }
    }

    private var styledSolution: some View { Solution(problem: problem, link: link, model: model).buttonStyle(.bordered).controlSize(.small).fixedSize() }
}

struct OpenLogButton: View {
    var body: some View { Button("Open Log") { NSWorkspace.shared.open(EnginePaths.installed.log) } }
}

// MARK: A Mac that is out of reach

/// Why the app has no connection to a Mac, in words that fit that Mac.
struct Outage {
    var title: String
    var detail: String
    var symbol: String

    init(_ failure: LinkFailure, of link: MachineLink, engine: EngineService) {
        symbol = link.machine.route.host == nil ? Icon.power.symbol : failure.symbol
        if link.machine.route.host != nil {
            (title, detail) = (failure.title, failure.hint(for: link.machine.route))
        } else if let problem = engine.problem {
            (title, detail) = (engine.state == .on ? "Something went wrong" : engine.title, problem.sentence)
        } else if case .otherVersion = failure, engine.work == nil {
            (title, detail) = ("The runner is from another version", "Start the one that came with this app. Running jobs finish first.")
        } else if engine.state == .on, engine.work == nil, engine.hasMark {
            let way = "Put Runnerlet into the Applications folder of your home folder, and open it there."
            (title, detail) = ("macOS may block the runner", "The app still has the mark of a download, and may not remove it itself. \(way)")
        } else if engine.state == .on, engine.work == nil {
            (title, detail) = ("The runner does not answer", "It is still starting, or it ended on its own. The log says more.")
        } else {
            (title, detail) = (engine.title, engine.detail)
        }
    }
}

extension LinkFailure {
    @MainActor fileprivate var symbol: String {
        switch self {
        case .engineStopped, .notInstalled: Icon.power.symbol
        case .unknownHostKey, .changedHostKey, .loginRefused: Icon.lock.symbol
        case .otherVersion: "arrow.triangle.2.circlepath"
        case .unknownHost, .connectionRefused, .timedOut, .noNetwork, .lost: "wifi.slash"
        }
    }
}

/// The ways back to a Mac that is out of reach.
struct OutageActions: View {
    let failure: LinkFailure
    let link: MachineLink
    let model: AppModel
    /// For the panel, which has no room for long buttons.
    var isSmall = false
    /// Asks for another address. Without it, a button leads to the Macs page.
    var changeAddress: (() -> Void)?

    var body: some View {
        Group {
            if link.machine.route.host != nil {
                if let command = failure.fix(for: link.machine.route) {
                    CommandButtons(command: command, isSmall: isSmall)
                } else if failure == .unknownHost {
                    Button("Change Address…") { if let changeAddress { changeAddress() } else { model.open(Place(.machines)) } }
                }
                if link.isTrying { ProgressView().controlSize(.small) }
                Button("Try Again") { link.retryNow() }.disabled(link.isTrying)
            } else if model.engine.state == .on, model.engine.work == nil, case .otherVersion = failure {
                Button("Start New Version") { Task { await model.engine.restart() } }
            } else if model.engine.state == .on, model.engine.work == nil {
                OpenLogButton()
                Button("Start Again") { Task { await model.engine.restart() } }
            } else {
                EngineStart(model: model)
            }
        }
        .task(id: failure) { if link.machine.route == .thisMac { await model.engine.refresh() } }
    }
}

/// Gets the runner of this Mac going, from wherever it is.
struct EngineStart: View {
    let model: AppModel

    var body: some View {
        if model.engine.work != nil {
            ProgressView().controlSize(.small)
        } else {
            switch model.engine.state {
            case .absent: Button("Run Jobs Here") { Task { await model.runJobsHere() } }.buttonStyle(.borderedProminent)
            case .older(let install):
                StartFreshButton(model: model)
                Button("Move Over") { Task { await model.moveOver(from: install) } }.buttonStyle(.borderedProminent)
            case .off: Button("Start") { Task { await model.engine.turnOn() } }.buttonStyle(.borderedProminent)
            case .on: EmptyView()
            }
        }
    }
}

/// Begins again with an empty runner, after a question.
struct StartFreshButton: View {
    let model: AppModel
    @State private var asks = false

    var body: some View {
        Button("Start Fresh…") { asks = true }.asksToStartFresh($asks, model: model)
    }
}

extension View {
    func asksToStartFresh(_ asks: Binding<Bool>, model: AppModel) -> some View {
        var isOlder: Bool { if case .older = model.engine.state { true } else { false } }
        return confirmationDialog(isOlder ? "Start fresh on this Mac?" : "Erase the runner on this Mac?", isPresented: asks) {
            Button(isOlder ? "Start Fresh" : "Erase", role: isOlder ? nil : .destructive) { Task { await model.startFresh() } }
        } message: {
            Text(isOlder
                ? "The older version finishes its running jobs and stops. Its files stay where they are, but its repositories and tokens do not come along. Jobs wait on GitHub until you add them here."
                : "Running jobs finish first. Then its tokens are deleted from the keychain, and the repositories, settings and history go to the Trash. The setup begins again. The images stay.")
        }
    }
}

extension AppModel {
    /// What the runner on this Mac does, and how many jobs it waits for.
    var engineDetail: String {
        guard let work = engine.work, [.stopping, .restarting, .clearing].contains(work), let now = myRunner?.snapshot, !now.running.isEmpty else {
            return engine.detail
        }
        let end = now.drainEndsAt.map { ", until \(Format.time($0)) at the latest" } ?? ""
        return "\(now.running.count == 1 ? "1 job finishes" : "\(now.running.count) jobs finish") first\(end)."
    }
}

extension EngineService {
    var title: String {
        switch (work, state) {
        case (.starting, _): "Starting…"
        case (.stopping, _): "Stopping…"
        case (.restarting, _): "Starting again…"
        case (.moving, _): "Moving over…"
        case (.clearing, _): "Setting up again…"
        case (nil, .absent): "This Mac runs no jobs"
        case (nil, .older): "An older version runs the jobs"
        case (nil, .off): "The runner is off"
        case (nil, .on): "The runner is on"
        }
    }

    var detail: String {
        switch (work, state) {
        case (.starting, _): "This takes a few seconds."
        case (.stopping, _), (.restarting, _): "Running jobs finish first."
        case (.moving, _): "Running jobs finish first, then the data is copied."
        case (.clearing, _): "Running jobs finish first."
        case (nil, .absent): "It can run GitHub Actions jobs, each in its own small VM."
        case (nil, .older): "Move its repositories, tokens, settings and history over, or start fresh. Its files stay."
        case (nil, .off): "Jobs wait on GitHub until you start it."
        case (nil, .on): "It starts with the Mac and keeps running when you quit this app."
        }
    }
}

// MARK: Commands

/// Runs a command in a Terminal window, where ssh can ask its questions, or
/// copies it.
struct CommandButtons: View {
    var command: String
    var isSmall = false
    @State private var problem: Note?

    var body: some View {
        Button("Fix in Terminal", systemImage: "terminal", action: run).labelStyle(.titleAndIcon).help(command).tells($problem)
        if isSmall { CopyButton(text: command, title: "Copy Command", isIcon: true) } else { SnippetButton(title: "Copy Command", snippet: .command(command)) }
    }

    private func run() {
        let shown = command.replacing("'", with: #"'\''"#)
        let script = """
            #!/bin/zsh
            clear
            print -r -- '$ \(shown)'
            \(command) && print '\\nThat worked. You can close this window and go back to Runnerlet.'

            """
        let file = FileManager.default.temporaryDirectory.appending(path: "Runnerlet.command")
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            guard NSWorkspace.shared.open(file) else { throw CocoaError(.fileReadUnknown) }
        } catch {
            problem = Note(text: "Terminal did not open. Copy the command and run it there.", isProblem: true)
        }
    }
}

/// Copies one short line at once and says so. `SnippetButton` shows it first.
struct CopyButton: View {
    var text: String
    var title: String
    var isIcon = false
    @State private var copied = false

    var body: some View {
        Button {
            Clipboard.put(text)
            copied = true
        } label: {
            let label = Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
            if isIcon { label.labelStyle(.iconOnly) } else { label.labelStyle(.titleAndIcon) }
        }
        .contentTransition(.symbolEffect(.replace))
        .help(text)
        .fades($copied)
    }
}

import RunnerKit
import RunnerWire
import SwiftUI

/// The app itself and the runner on this Mac.
struct GeneralPage: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                let login = model.login
                Toggle(isOn: Binding(get: { login.state == .on }, set: { login.set($0) })) {
                    Text("Open at login")
                    Text("The menu bar item is there as soon as you log in.")
                }
                .disabled(login.state == .blocked)
                if login.state == .blocked {
                    SettingRow("macOS blocks this", "Allow Runnerlet under Login Items & Extensions.") {
                        Button("Open System Settings", action: login.openSystemSettings)
                    }
                }
                if let problem = login.problem {
                    NoteRow(note: Note(text: problem, isProblem: true)) { Button("Open System Settings", action: login.openSystemSettings) }
                }
            }
            Section("Colors") { ColorModePicker(mode: $settings.value.colors) }
            Section("Runner on this Mac") {
                EngineRow(model: model)
                if let problem = model.engine.problem { NoteRow(note: Note(text: problem.sentence, isProblem: true)) { OpenLogButton() } }
                if model.showsTool { MissingTool(model: model) }
            }
            if model.engine.state == .on || model.engine.state == .off {
                Section("Files") {
                    SettingRow("Data", "Settings, history and image builds. The tokens are not in there, but in the macOS keychain.") {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([EnginePaths.installed.data]) }
                    }
                    SettingRow("Log", "What the runner writes while it works.") {
                        OpenLogButton()
                    }
                }
                Section {
                    SettingRow("Erase and set up again", "Deletes the tokens and moves the settings and the history to the Trash. The images stay.") {
                        EraseButton(model: model).disabled(model.engine.work != nil)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Whether this Mac runs jobs, and the button that changes it.
private struct EngineRow: View {
    let model: AppModel
    @State private var asksToStop = false

    var body: some View {
        let engine = model.engine
        SettingRow(engine.title, model.engineDetail) {
            if engine.state == .on, engine.work == nil {
                Button("Stop…") { asksToStop = true }
            } else {
                HStack(spacing: 8) {
                    if engine.work != nil, let link = model.myRunner, link.snapshot?.running.isEmpty == false {
                        Button("Show Jobs") { model.open(Place(.overview), on: link) }
                    }
                    EngineStart(model: model)
                }
            }
        }
        .confirmationDialog("Stop the runner on this Mac?", isPresented: $asksToStop) {
            Button("Stop Runner") { Task { await engine.turnOff() } }
        } message: {
            Text("Running jobs finish first. After that, jobs wait on GitHub until you start the runner again. To hold them for a while only, pause the runner.")
        }
    }
}

private struct EraseButton: View {
    let model: AppModel
    @State private var asks = false

    var body: some View { RiskyButton("Erase…") { asks = true }.asksToStartFresh($asks, model: model) }
}

/// For a form. A card needs `MissingToolCard`.
struct MissingTool: View {
    let model: AppModel

    var body: some View {
        SettingRow(model.missingTool.title, model.missingTool.detail) { InstallTool(model: model).buttonStyle(.bordered) }
    }
}

struct MissingToolCard: View {
    let model: AppModel

    var body: some View {
        Card {
            HStack(spacing: 12) {
                IconTile(icon: model.hasContainerTool ? .power : .install, color: .attention, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.missingTool.title).fontWeight(.medium)
                    Text(model.missingTool.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                InstallTool(model: model).buttonStyle(.bordered)
            }
        }
    }
}

extension AppModel {
    fileprivate var missingTool: (title: String, detail: String) {
        hasContainerTool
            ? ("Apple’s container service is off", "The tool is here. Its service runs the VMs.")
            : ("Apple’s container tool is missing", "It runs the VMs. It comes from Apple and has about 170 MB. macOS asks for your password.")
    }
}

/// Brings the container tool to this Mac, and says how far it is.
struct InstallTool: View {
    let model: AppModel

    var body: some View {
        let tool = model.tool
        HStack(spacing: 8) {
            if let step = tool.step {
                step.sign.controlSize(.small)
                Text(step.words).foregroundStyle(.secondary).monospacedDigit()
                if tool.canCancel { Button("Cancel", action: tool.cancel) }
            } else {
                Button(tool.lacksOnlyService ? "Start" : "Install", action: model.installTool)
            }
        }
        .fixedSize()
        .popover(isPresented: Binding(get: { tool.problem != nil }, set: { if !$0 { tool.problem = nil } }), arrowEdge: .bottom) {
            if let problem = tool.problem { failure(problem) }
        }
    }

    private func failure(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            NoteRow(note: Note(text: problem, isProblem: true))
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if model.tool.lacksOnlyService {
                    CommandButtons(command: "container system start", isSmall: true).buttonStyle(.bordered)
                } else {
                    Link("Download by Hand", destination: ContainerTool.download).buttonStyle(.bordered)
                }
                Button("Try Again", action: model.installTool).buttonStyle(.borderedProminent)
            }
        }
        .padding(14).frame(width: 320)
    }
}

private extension ToolInstaller.Step {
    @ViewBuilder var sign: some View {
        if case .download(let part) = self, part > 0 { ProgressView(value: part).progressViewStyle(.circular) } else { ProgressView() }
    }

    var words: String {
        switch self {
        case .download(let part): "Downloading \(Format.percent(part))"
        case .check: "Checking…"
        case .install: "Installing…"
        case .start: "Starting the service…"
        }
    }
}

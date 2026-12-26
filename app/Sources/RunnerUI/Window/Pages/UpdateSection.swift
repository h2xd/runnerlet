import RunnerKit
import SwiftUI

/// The version of this app: what is new in it, whether there is a newer one,
/// and the button that installs that.
struct UpdateSection: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Section {
            if model.updater.app != nil {
                SettingRow(title, detail) { UpdateButton(model: model) }
                Toggle(isOn: $settings.value.looksForUpdates) {
                    Text("Look for new versions")
                    Text("Asks GitHub once a day. Nothing is installed before you press Update.")
                }
            }
            LinkRow(title: "What’s New", detail: "What this version brings, and newer ones.", url: GitHubPage.release(model.newVersion ?? model.version))
        }
        if !model.olderMacs.isEmpty {
            Section("Other Macs") {
                ForEach(model.olderMacs, id: \.link.id) { mac in
                    SettingRow("\(mac.link.name) has Runnerlet \(mac.version)", "Open Runnerlet on that Mac and update it there. macOS may ask for its password.") { EmptyView() }
                }
            }
        }
    }

    private var title: String {
        guard let version = model.newVersion else { return model.settings.value.newestVersion == nil ? "New versions" : "No newer version" }
        return "Runnerlet \(version) is here"
    }

    private var detail: String {
        guard model.newVersion != nil else { return "You have \(model.version)." }
        guard model.fleet.links.contains(where: { $0.machine.route == .thisMac }) else { return "The app opens again when it is done." }
        return "Running jobs finish first. Then press Allow… and enter the password of your Mac, once for each token. New jobs wait until you do."
    }
}

private struct UpdateButton: View {
    let model: AppModel

    var body: some View {
        let updater = model.updater
        HStack(spacing: 8) {
            if let step = updater.step {
                if case .download(let part) = step, part > 0 { ProgressView(value: part).progressViewStyle(.circular).controlSize(.small) } else { ProgressView().controlSize(.small) }
                Text(step.words).foregroundStyle(.secondary).monospacedDigit()
                if updater.canCancel { Button("Cancel", action: updater.cancel) }
            } else if model.newVersion != nil {
                // Another work of this window would stop halfway.
                Button("Update", action: model.update).buttonStyle(.borderedProminent).disabled(model.isBusy)
            } else {
                Button("Look Now") { Task { await model.lookForUpdate() } }
            }
        }
        .fixedSize()
        .popover(isPresented: Binding(get: { updater.problem != nil }, set: { if !$0 { updater.problem = nil } }), arrowEdge: .bottom) {
            if let problem = updater.problem {
                NoteRow(note: Note(text: problem, isProblem: true), isNarrow: true) { Link("Download by Hand", destination: GitHubPage.releases) }
                    .padding(14).frame(width: 320)
            }
        }
    }
}

private extension AppUpdater.Step {
    var words: String {
        switch self {
        case .look: "Looking…"
        case .download(let part): "Downloading \(Format.percent(part))"
        case .check: "Checking…"
        case .install: "Installing…"
        case .restart: "Opening it…"
        }
    }
}

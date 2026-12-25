import RunnerKit
import RunnerWire
import SwiftUI
import UniformTypeIdentifiers

/// The Macs that the app watches.
struct MachinesPage: View {
    let model: AppModel
    @State private var edited: Edit?

    /// A Mac of the list, or a new one.
    private struct Edit: Identifiable {
        var machine: Machine?
        var id: Machine.ID? { machine?.id }
    }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                ForEach($settings.value.machines) { $machine in
                    MachineRow(machine: $machine, link: model.fleet[machine.id], model: model, isMovable: settings.value.machines.count > 1) { edited = Edit(machine: machine) }
                        .movable(machine, in: $settings.value.machines)
                }
                if model.hidesThisMac {
                    HStack(spacing: 12) {
                        IconTile(icon: .mac, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("This Mac").fontWeight(.medium)
                            Text("Its runner works, but the app does not show it.").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Button("Show It", action: model.showThisMac).buttonStyle(.bordered).controlSize(.small)
                    }
                    .padding(.vertical, 4).padding(.leading, settings.value.machines.count > 1 ? 24 : 0)
                } else if settings.value.machines.isEmpty {
                    Notice(title: "No Mac yet", detail: "Run jobs on this Mac, or watch one that does.") {
                        IconTile(icon: .mac, size: 36)
                    } actions: {
                        EngineStart(model: model)
                    }
                    .padding(.vertical, 4)
                }
                AddButton("Watch Another Mac…") { edited = Edit() }
            } header: {
                Text("Macs in this app")
            }
            if let link = model.fleet.links.first(where: { $0.machine.route == .thisMac }), link.snapshot != nil { GuestsSection(link: link) }
        }
        .formStyle(.grouped)
        .sheet(item: $edited) { MacSheet(model: model, edited: $0.machine) }
    }
}

private struct MachineRow: View {
    @Binding var machine: Machine
    let link: MachineLink?
    let model: AppModel
    var isMovable: Bool
    var edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row
            if let link, let failure = link.failure {
                let outage = Outage(failure, of: link, engine: model.engine)
                VStack(alignment: .leading, spacing: 8) {
                    Text(outage.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) { OutageActions(failure: failure, link: link, model: model, changeAddress: edit) }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                .padding(.leading, isMovable ? 72 : 48)
            }
        }
        .padding(.vertical, 4)
    }

    private var row: some View {
        HStack(spacing: 12) {
            if isMovable { Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).frame(width: 12).help("Drag to change the order") }
            if let link { StateBadge(state: MachineState(link, engine: model.engine)) } else { IconTile(icon: .mac, size: 36) }
            VStack(alignment: .leading, spacing: 2) {
                Text(link?.name ?? machine.nickname).fontWeight(.medium).lineLimit(1)
                Text(words).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            Toggle("Show in menu bar", isOn: $machine.inMenuBar).toggleStyle(.checkbox).fixedSize()
            Button("Edit…", action: edit).buttonStyle(.bordered).controlSize(.small)
        }
    }

    private var words: String {
        let place = machine.route.host.map { "SSH to \($0)" } ?? "This Mac"
        return link.map { "\(place), \(MachineState($0, engine: model.engine).words.lowercasedFirst)" } ?? place
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// Adds a Mac, or changes the name and the address of one. A new address is
/// tried first.
struct MacSheet: View {
    let model: AppModel
    /// Nil adds one.
    var edited: Machine?
    @Environment(\.dismiss) private var dismiss
    @State private var host: String
    @State private var name: String
    @State private var trial: MachineLink?
    @State private var suggestions: [String] = []
    @State private var asksToRemove = false
    @State private var invitation: URL?

    init(model: AppModel, edited: Machine? = nil) {
        (self.model, self.edited) = (model, edited)
        _host = State(initialValue: edited?.route.host ?? "")
        _name = State(initialValue: edited?.nickname ?? "")
    }

    private var isThisMac: Bool { edited?.route == .thisMac }
    private var isInvited: Bool { edited?.route.isInvited ?? false }
    /// Whether the address has to be tried before it is saved.
    private var isNewHost: Bool { !isThisMac && host != edited?.route.host }
    private var link: MachineLink? { edited.flatMap { model.fleet[$0.id] } }

    var body: some View {
        if let invitation { JoinSheet(model: model, file: invitation) } else { form }
    }

    private var form: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: edited == nil ? .watch : .mac, title: edited == nil ? "Watch Another Mac" : link?.name ?? "Mac",
                detail: isThisMac ? "The Mac that this app runs on." : "This Mac shows its jobs and can stop them.")
            SheetForm {
                if edited == nil {
                    Section {
                        SettingRow("With an invitation", "On the other Mac, open Macs in Runnerlet, choose “Invite a Mac…” and send the file here with AirDrop. Then open it.") {
                            Button("Open Invitation…", action: pick).buttonStyle(.bordered)
                        }
                    }
                }
                Section {
                    if edited != nil {
                        SettingRow("Name", "Only in this app.") { InputField(title: "Name", prompt: link?.snapshot?.machine.name ?? "Its own name", text: $name) }
                    }
                    if !isThisMac {
                        SettingRow(edited == nil ? "Or with your own SSH key" : "Address", isInvited ? "Where this Mac finds it." : "The address, as you write it behind “ssh”.") {
                            InputField(title: "Address", prompt: "macmini.local", text: $host)
                                .onSubmit(save)
                                .onChange(of: host) { stop() }
                        }
                        if !isInvited, !unused.isEmpty {
                            LabeledContent("From your SSH config") {
                                Menu("Choose") { ForEach(unused, id: \.self) { name in Button(name) { host = name } } }.fixedSize()
                            }
                        }
                    }
                } footer: {
                    if !isThisMac {
                        Text(host.isEmpty || LineConnection.isValidHost(host)
                            ? "The other Mac needs this app too, and Remote Login has to be on there. If your user name is different there, write name@address."
                            : "An address has no spaces and does not start with a dash.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let trial { Section { outcome(trial) } }
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
            Divider()
            HStack(spacing: 8) {
                if edited != nil { if isThisMac { Button("Hide…") { asksToRemove = true } } else { RiskyButton("Remove…") { asksToRemove = true } } }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(!isNewHost ? "Save" : trial?.failure == nil ? "Connect" : "Try Again", action: save).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).disabled(isNewHost && !LineConnection.isValidHost(host) || isTrying)
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: EditSheet<EmptyView>.width)
        .buttonBorderShape(.capsule)
        .task { suggestions = SSHConfig.hosts() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in trial?.retryNow() }
        .onChange(of: trial?.isOnline) { if trial?.isOnline == true { keep() } }
        .onDisappear(perform: stop)
        // The user opened the invitation that this sheet asks for. Its own sheet
        // comes only when this one is gone.
        .onChange(of: model.errand) { if model.errand != nil { dismiss() } }
        .confirmationDialog(isThisMac ? "Hide this Mac?" : "Stop watching \(link?.name ?? "this Mac")?", isPresented: $asksToRemove) {
            Button(isThisMac ? "Hide" : "Remove", role: .destructive) {
                if let edited { model.stopWatching(edited) }
                dismiss()
            }
        } message: {
            Text(isThisMac ? "Its runner goes on. You can show it again on this page."
                : isInvited ? "Its runner goes on. To watch it again, you need a new invitation." : "Its runner goes on. You can add it again at any time.")
        }
    }

    @ViewBuilder private func outcome(_ link: MachineLink) -> some View {
        if let failure = link.failure {
            VStack(alignment: .leading, spacing: 8) {
                NoteRow(note: Note(text: failure.title, isProblem: true)).fontWeight(.semibold)
                Text(failure.hint(for: link.machine.route)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let command = failure.fix(for: link.machine.route) { HStack { CommandButtons(command: command) }.buttonStyle(.bordered).controlSize(.small) }
            }
        } else {
            HStack { ProgressView().controlSize(.small); Text("Connecting to \(host)…").foregroundStyle(.secondary) }
        }
    }

    private var isTrying: Bool { trial.map { $0.failure == nil } ?? false }

    private var unused: [String] {
        let used = model.settings.value.machines.compactMap(\.route.host)
        return suggestions.filter { !used.contains($0) }
    }

    private func save() {
        stop()
        guard isNewHost else { return keep() }
        guard LineConnection.isValidHost(host) else { return }
        // The key of an invited Mac goes with its ID.
        let link = MachineLink(edited.map { Machine(id: $0.id, route: $0.route.isInvited ? .invited(host) : .ssh(host)) } ?? Machine(route: .ssh(host)))
        link.start()
        trial = link
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.message = "Choose the invitation of the other Mac. AirDrop puts it into Downloads."
        panel.allowedContentTypes = [UTType(filenameExtension: Invitation.fileExtension)].compactMap(\.self)
        panel.directoryURL = .downloadsDirectory
        if panel.runModal() == .OK { invitation = panel.url }
    }

    private func stop() {
        trial?.stop()
        trial = nil
    }

    /// Takes over what the sheet says, and the address that answered.
    private func keep() {
        let machines = model.settings.value.machines
        if let place = machines.firstIndex(where: { $0.id == edited?.id }) {
            model.settings.value.machines[place].nickname = name.trimmingCharacters(in: .whitespaces)
            if let route = trial?.machine.route { model.settings.value.machines[place].route = route }
        } else if let machine = trial?.machine, !machines.contains(where: { $0.route == machine.route }) {
            model.settings.value.machines.append(machine)
        }
        dismiss()
    }
}

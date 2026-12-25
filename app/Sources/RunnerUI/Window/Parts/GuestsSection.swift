import AppKit
import RunnerKit
import RunnerWire
import SwiftUI

/// The other Macs that may watch this one. For a form.
struct GuestsSection: View {
    let link: MachineLink
    @State private var list: GuestList?
    @State private var problem: RequestError?
    /// Why a Mac is still in the list.
    @State private var notRemoved: Note?
    @State private var version = 0
    @State private var invites = false
    @State private var leaving: GuestList.Guest?
    @State private var isRemoving: GuestList.Guest.ID?

    var body: some View {
        Section {
            if let list { ForEach(list.guests) { row($0) } }
            if let problem, problem != .offline { NoteRow(note: Note(notLoaded: problem)) { Button("Try Again") { version += 1 } } }
            if let notRemoved { NoteRow(note: notRemoved) }
            AddButton("Invite a Mac…") { invites = true }.disabled(!link.isOnline)
        } header: {
            Text("Macs that may watch this one")
        } footer: {
            Text("These Macs see usage and jobs, and can stop a job. Settings and tokens stay on this Mac.")
        }
        .loads(from: link, .guests, attempt: version) {
            switch $0 {
            case .success(let now): (list, problem) = (now, nil)
            case .failure(let error): problem = error
            }
        }
        .sheet(isPresented: $invites, onDismiss: { version += 1 }) { InviteSheet(link: link) }
        .confirmationDialog(
            "Stop letting \(leaving?.name ?? "this Mac") watch?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } },
            presenting: leaving
        ) { guest in
            Button("Remove", role: .destructive) { remove(guest) }
        } message: { _ in
            Text("Its connection ends at once. To let it watch again, send it a new invitation.")
        }
    }

    private func row(_ guest: GuestList.Guest) -> some View {
        HStack(spacing: 12) {
            IconTile(icon: guest.name == nil ? .send : .mac, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(guest.name.map { $0.isEmpty ? "A Mac without a name" : $0 } ?? "Open invitation").fontWeight(.medium).lineLimit(1)
                Text(guest.expiresAt.map { "Works once, until \(Format.time($0))" } ?? "Can watch and stop jobs").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Group {
                if isRemoving == guest.id { ProgressView() } else if guest.name == nil { Button("Take Back") { remove(guest) } } else { RiskyButton("Remove…") { leaving = guest } }
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private func remove(_ guest: GuestList.Guest) {
        (isRemoving, notRemoved) = (guest.id, nil)
        Task {
            do { _ = try await link.ask(.removeGuest(guest.id)) } catch { notRemoved = Note(error) }
            isRemoving = nil
            version += 1
        }
    }
}

/// Makes an invitation and sends it, and waits for the Mac that takes it.
struct InviteSheet: View {
    let link: MachineLink
    @State private var list: GuestList?
    @State private var invitation: Invitation?
    @State private var problem: Note?
    /// Why the list does not say who came.
    @State private var lost: RequestError?
    @State private var now = Date.now
    @State private var isMaking = false
    @State private var courier = Courier()
    @Environment(\.dismiss) private var dismiss

    init(link: MachineLink, invitation: Invitation? = nil) {
        self.link = link
        _invitation = State(initialValue: invitation)
    }

    /// The Mac that took the invitation.
    private var guest: String? { list?.guests.first { $0.id == invitation?.id }?.name }
    private var isTooOld: Bool { invitation.map { $0.expiresAt <= now } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(icon: .send, title: "Invite a Mac", detail: "It shows the jobs, CPU and RAM of this Mac, and it can stop a job. Nothing else.")
            VStack(alignment: .leading, spacing: 14) {
                SheetForm { Section { steps } }
                if let problem { ProblemBox(problem) } else if let lost { ProblemBox(Note(notLoaded: lost)) }
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
            Divider()
            HStack(spacing: 8) {
                if guest == nil, list?.isRemoteLoginOn == true { Button("Save File…") { make(then: save) }.disabled(isMaking) }
                Spacer()
                if guest != nil {
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button(invitation == nil ? "Cancel" : "Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    if list?.isRemoteLoginOn == false {
                        Button("Open System Settings") { NSWorkspace.shared.open(Self.remoteLogin) }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    } else {
                        Button(isTooOld ? "Send a New One…" : "Send with AirDrop…") { make(then: send) }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(list == nil || isMaking)
                    }
                }
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: EditSheet<EmptyView>.width)
        .buttonBorderShape(.capsule)
        .animation(.smooth, value: list)
        .task(follow)
    }

    @ViewBuilder private var steps: some View {
        if let guest {
            row(IconTile(icon: .done, color: .passed), "\(guest.isEmpty ? "The other Mac" : guest) can watch now", "You can stop that at any time on this page.")
        } else if list?.isRemoteLoginOn == false {
            row(
                IconTile(icon: .lock, color: .attention), "Turn on Remote Login first",
                "The other Mac connects through it. It is in System Settings, under General and Sharing. Then come back here.")
        } else {
            row(number(1), "Send the invitation", "With AirDrop, or as a file in any other way. It works once, for one hour.")
            row(number(2), "Open it on the other Mac", "It is in Downloads there. The other Mac needs Runnerlet too.")
            if isTooOld {
                row(IconTile(icon: .clock, color: .attention), "This invitation is too old now", "Nobody opened it in time. Send a new one.")
            } else if let invitation {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small).frame(width: 32)
                    Text("Waiting for the other Mac until \(Format.time(invitation.expiresAt))…").foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func number(_ count: Int) -> some View {
        StepNumber(count).frame(width: 32)
    }

    private func row(_ sign: some View, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            sign
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
    }

    /// The other Mac and System Settings change things outside of the app.
    private func follow() async {
        while !Task.isCancelled, guest == nil {
            do throws(RequestError) { (list, lost) = (try await link.ask(.guests), nil) } catch { lost = error }
            now = .now
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func make(then use: @escaping (URL) -> Void) {
        (isMaking, problem) = (true, nil)
        Task {
            do {
                let ready: Invitation
                if let invitation, invitation.expiresAt > .now { ready = invitation } else { ready = try await link.ask(.invite) }
                invitation = ready
                use(try courier.pack(ready))
            } catch {
                problem = Note(error)
            }
            isMaking = false
        }
    }

    private func send(_ file: URL) {
        if courier.send(file) { return }
        problem = Note(text: "AirDrop is off on this Mac. Turn on Wi-Fi and Bluetooth, or save the file and bring it over another way.", isProblem: true)
    }

    private func save(_ file: URL) {
        defer { courier.clean() }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.message = "Whoever opens this file first can watch this Mac."
        guard panel.runModal() == .OK, let place = panel.url else { return }
        do {
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.copyItem(at: file, to: place)
        } catch {
            problem = Note(error)
        }
    }

    private static let remoteLogin = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension?Services_RemoteLogin")!
}

/// Takes the file of an invitation to AirDrop.
private final class Courier: NSObject, NSSharingServiceDelegate {
    private var service: NSSharingService?
    private let folder = FileManager.default.temporaryDirectory.appending(path: "invitation-\(UUID())", directoryHint: .isDirectory)

    func pack(_ invitation: Invitation) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appending(path: invitation.fileName)
        try invitation.write(to: file)
        return file
    }

    /// False when this Mac has no AirDrop now.
    func send(_ file: URL) -> Bool {
        guard let airDrop = NSSharingService(named: .sendViaAirDrop), airDrop.canPerform(withItems: [file]) else { return false }
        service = airDrop
        airDrop.delegate = self
        airDrop.perform(withItems: [file])
        return true
    }

    func clean() { try? FileManager.default.removeItem(at: folder) }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { clean() }
    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) { clean() }
}

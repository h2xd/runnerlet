import RunnerKit
import RunnerWire
import SwiftUI

/// The iPhones that get a message when something is wrong, and what they hear
/// about.
struct AlertsPage: View {
    let link: MachineLink
    let model: AppModel
    @State private var phones: [Phone]?
    @State private var problem: RequestError?
    /// Why a phone is still in the list.
    @State private var notRemoved: Note?
    @State private var version = 0
    @State private var leaving: Phone?
    @State private var isRemoving: Phone.ID?

    var body: some View {
        ZStack {
            // All at once, so that nothing jumps.
            if phones == [], problem == nil { offer } else if phones != nil || problem != nil { form } else { Waiting().wholePage() }
        }
        // The sheet that adds a phone closes, and it may be there.
        .loads(from: link, .phones, attempt: version * 2 + (model.errand == nil ? 0 : 1)) {
            switch $0 {
            case .success(let list): (phones, problem) = (list.phones, nil)
            case .failure(let error): problem = error
            }
        }
        .confirmationDialog(
            "Send no more messages to \(leaving?.name ?? "this iPhone")?",
            isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, presenting: leaving
        ) { phone in
            Button("Remove", role: .destructive) { remove(phone) }
        } message: { _ in
            Text("To add it again, open Runnerlet on it and send it to this Mac once more.")
        }
    }

    private var form: some View {
        RunnerForm(link: link, settings: .alertSettings, save: { .save($0) }) { $alerts in
            if let problem, problem != .offline {
                Section { NoteRow(note: Note(notLoaded: problem)) { Button("Try Again") { version += 1 } } }
            }
            if let notRemoved { Section { NoteRow(note: notRemoved) } }
            if let phones, !phones.isEmpty {
                Section {
                    ForEach(phones) { row($0) }
                    AddButton("Add Another iPhone…") { model.errand = .addPhone(nil) }
                } header: {
                    Text("Who gets messages")
                } footer: {
                    Text("The same problem comes at most once a day. Only your iPhone can read the messages. Apple just passes them on.")
                }
                Section("Tell me when") {
                    toggle("Something needs you", "A token is refused or expires soon, or an image build failed.", $alerts.setupProblems)
                    toggle("A job is in trouble", "A VM did not start or looks frozen.", $alerts.vmTrouble)
                    toggle("The Mac is short of RAM", nil, $alerts.pressure)
                    toggle("The runner starts or stops", nil, $alerts.lifecycle)
                    toggle("A runner image was built", nil, $alerts.imageUpdated)
                }
            }
        }
    }

    /// What the messages are good for, while there is no phone.
    private var offer: some View {
        EmptyPage(
            title: "Hear about problems on your iPhone",
            detail: "If you like, a message comes when a token expires, a job is in trouble or an image build fails. You choose which. A test shows that it works. There is no other app or account to set up."
        ) {
            IconTile(icon: .phone, size: 56)
        } actions: {
            Button("Add Your iPhone…") { model.errand = .addPhone(nil) }.buttonStyle(.borderedProminent)
        }
        .disabled(!link.isOnline)
    }

    private func row(_ phone: Phone) -> some View {
        HStack(spacing: 12) {
            IconTile(icon: .phone, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(phone.name).fontWeight(.medium).lineLimit(1)
                Text("Added \(Format.day(phone.addedAt))").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Group {
                ActionButton(title: "Send Test") {
                    // A phone that takes no more messages leaves the list.
                    defer { version += 1 }
                    return Note(try await link.ask(.testPhone(phone.id)))
                }
                if isRemoving == phone.id { ProgressView() } else { RiskyButton("Remove…") { leaving = phone } }
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private func toggle(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
            if let detail { Text(detail) }
        }
    }

    private func remove(_ phone: Phone) {
        (isRemoving, notRemoved) = (phone.id, nil)
        Task {
            do { _ = try await link.ask(.removePhone(phone.id)) } catch { notRemoved = Note(error) }
            isRemoving = nil
            version += 1
        }
    }
}

/// On a Mac that only watches. The messages come from the Mac that runs the
/// jobs, and only that one can add a phone.
struct AlertsElsewhere: View {
    let name: String

    var body: some View {
        EmptyPage(
            title: "Add your iPhone on \(name)",
            detail: "Messages come from the Mac that runs the jobs. Open Runnerlet on \(name), and add it on the Alerts page. Send Test on the same page shows that it works."
        ) {
            IconTile(icon: .phone, size: 56)
        } actions: {}
        .wholePage()
    }
}

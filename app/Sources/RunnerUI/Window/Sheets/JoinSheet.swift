import RunnerKit
import RunnerWire
import SwiftUI

/// Opens the invitation of another Mac, and watches that Mac from then on.
struct JoinSheet: View {
    let model: AppModel
    let file: URL
    @State private var problem: Note?
    @State private var invitation: Invitation?
    @State private var work: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: .watch, title: invitation.map { "Watch \($0.name)?" } ?? "Watch Another Mac",
                detail: "This Mac shows its jobs, CPU and RAM, and it can stop a job. It cannot change settings there or see tokens.")
            VStack(alignment: .leading, spacing: 14) {
                if let invitation {
                    SheetForm {
                        Section {
                            LabeledContent("Address", value: invitation.address)
                            LabeledContent("Works until", value: Format.time(invitation.expiresAt))
                        } footer: {
                            Text("This Mac makes a key of its own for \(invitation.name) and keeps it. The one in the file works only once.")
                        }
                    }
                }
                if let problem { ProblemBox(problem) }
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
            Divider()
            HStack(spacing: 8) {
                Spacer()
                if work != nil {
                    ProgressView().controlSize(.small)
                    Text("Connecting…").font(.callout).foregroundStyle(.secondary).padding(.trailing, 4)
                }
                if invitation == nil {
                    Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) {
                        work?.cancel()
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                    Button(problem == nil ? "Watch" : "Try Again", action: join).buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction).disabled(work != nil)
                }
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: EditSheet<EmptyView>.width)
        .buttonBorderShape(.capsule)
        .onAppear(perform: read)
    }

    private func read() {
        func stop(_ why: String) { problem = Note(text: why, isProblem: true) }
        do {
            let found = try Invitation(file: file)
            if model.settings.value.machines.contains(where: { $0.id == found.id }) {
                stop("This Mac watches \(found.name) already.")
            } else if found.isFromThisMac {
                stop("This invitation is from this very Mac. Send it to the Mac that shall watch, and open it there.")
            } else if found.expiresAt < .now {
                stop("This invitation is too old. Make a new one on \(found.name).")
            } else {
                invitation = found
            }
        } catch {
            problem = Note(error)
        }
    }

    private func join() {
        guard let invitation else { return }
        problem = nil
        work = Task {
            do {
                let machine = try await invitation.accept()
                if Task.isCancelled {
                    WatchKey(for: machine.id).forget()
                } else {
                    dismiss()
                    model.watch(machine)
                }
            } catch {
                problem = Note(error)
            }
            work = nil
        }
    }
}

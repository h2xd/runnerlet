import CoreImage.CIFilterBuiltins
import RunnerKit
import RunnerWire
import SwiftUI

/// Shows how an iPhone gets messages, and takes what it hands over.
struct AddPhoneSheet: View {
    /// The runner that sends the messages. Nil when this Mac has none.
    let link: MachineLink?
    @State private var pass: PhonePass?
    @State private var name = ""
    @State private var isDone = false
    @State private var isWorking = false
    @State private var problem: Note?
    @Environment(\.dismiss) private var dismiss

    /// With the file from an iPhone, or without one to show the way.
    init(link: MachineLink?, file: URL? = nil) {
        self.link = link
        let pass = file.flatMap(PhonePass.init(file:))
        _pass = State(initialValue: link == nil ? nil : pass)
        _name = State(initialValue: pass?.name ?? "")
        if link == nil {
            let why = "This Mac runs no jobs, so it has nothing to tell. Send the file to the Mac that runs them, and open it there."
            _problem = State(initialValue: Note(text: why, isProblem: true))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(icon: .phone, title: title, detail: detail)
            VStack(alignment: .leading, spacing: 14) {
                if link != nil { content }
                if let problem { ProblemBox(problem) }
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
            Divider()
            HStack(spacing: 8) {
                Spacer()
                if isWorking {
                    ProgressView().controlSize(.small)
                    Text("Sending a first message…").font(.callout).foregroundStyle(.secondary).padding(.trailing, 4)
                }
                buttons
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: EditSheet<EmptyView>.width)
        .buttonBorderShape(.capsule)
    }

    private var title: String { isDone ? "\(name) is connected" : pass == nil ? "Add Your iPhone" : "Send messages to this iPhone?" }

    private var detail: String {
        if isDone { return "A first message is on it now. On the Alerts page you choose what it hears about." }
        return pass == nil ? "It gets a message when something needs you, wherever you are." : "It hears about problems of \(link?.name ?? "this Mac"). It can change nothing here."
    }

    @ViewBuilder private var content: some View {
        if isDone {
            EmptyView()
        } else if pass != nil {
            SheetForm {
                Section {
                    SettingRow("Name", "Only in your list, to tell devices apart.") { InputField(title: "Name", prompt: "iPhone", text: $name) }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 8) {
                    PageCode(address: PhonePass.home.absoluteString)
                    Text(PhonePass.home.absoluteString.replacing(/^https:\/\/|\/$/, with: ""))
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 14) {
                    step(1, "Point its camera at the code", "The Runnerlet page opens in Safari.")
                    step(2, "Add it to the Home Screen", "Tap Share and Add to Home Screen. Then open Runnerlet from there and tap Turn On Messages.")
                    step(3, "Send it to this Mac", "Tap Send to Mac, pick this Mac in AirDrop and open the file here. Or tap Copy there and Paste here.")
                }
                .padding(.top, 2)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var buttons: some View {
        if isDone || link == nil {
            Button(isDone ? "Done" : "Close") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        } else {
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            if pass == nil {
                Button("Paste", systemImage: "doc.on.clipboard", action: paste).buttonStyle(.borderedProminent).keyboardShortcut("v")
            } else {
                Button(problem == nil ? "Connect" : "Try Again", action: connect).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).disabled(isWorking || name.isEmpty)
            }
        }
    }

    private func step(_ count: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            StepNumber(count)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func paste() {
        guard let found = NSPasteboard.general.string(forType: .string).flatMap(PhonePass.init(text:)) else {
            let why = "There is nothing from your iPhone on the clipboard. Tap Copy on its Runnerlet page, then Paste here. "
                + "This needs the same Apple Account, Wi-Fi and Bluetooth on both."
            problem = Note(text: why, isProblem: true)
            return
        }
        (pass, name, problem) = (found, found.name, nil)
    }

    private func connect() {
        guard let link, var pass else { return }
        pass.name = name
        (isWorking, problem) = (true, nil)
        Task {
            do {
                _ = try await link.ask(.addPhone(pass))
                isDone = true
            } catch {
                problem = Note(error)
            }
            isWorking = false
        }
    }
}

/// A code for the camera of the phone.
private struct PageCode: View {
    let address: String

    var body: some View {
        if let code {
            Image(nsImage: code).interpolation(.none).resizable().frame(width: 132, height: 132)
                .padding(10).background(.white, in: .rect(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Code for the camera of your iPhone")
        }
    }

    private var code: NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(address.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}

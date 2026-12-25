import RunnerKit
import RunnerWire
import SwiftUI

/// A text to take along: a file for GitHub, a command, or a prompt.
struct Snippet {
    var title: String
    /// Where it goes.
    var detail: String
    var icon: Icon
    var code: Code

    static func workflow(label: String) -> Snippet {
        Snippet(title: "First workflow", detail: "Goes into the repository as \(FirstWorkflow.path)", icon: .file,
                code: Code(FirstWorkflow.text(label: label), .yaml))
    }

    static func runsOn(_ label: String) -> Snippet {
        Snippet(title: "Send a job to this Mac", detail: "Goes into a workflow of the repository. The line with “runs-on” is the one that counts.", icon: .job,
                code: Code(RunsOn.text(label: label), .yaml))
    }

    static func prompt(_ prompt: AgentPrompt) -> Snippet {
        Snippet(title: "Agent prompt", detail: "Paste it into Claude Code, Codex or Cursor, opened in the repository.", icon: .prompt,
                code: Code(prompt.text, .markdown))
    }

    static func command(_ command: String) -> Snippet {
        Snippet(title: "Command", detail: "Run it in Terminal on this Mac.", icon: .terminal, code: Code(command, .shell))
    }
}

extension Code {
    var highlighted: AttributedString { lines.map(Self.highlighted).reduce(into: AttributedString()) { $0 += ($0.characters.isEmpty ? "" : "\n") + $1 } }

    fileprivate static func highlighted(_ line: [Piece]) -> AttributedString {
        line.reduce(into: AttributedString()) { text, piece in
            var part = AttributedString(piece.text)
            part.foregroundColor = piece.kind.color
            if piece.kind == .heading { part.inlinePresentationIntent = .stronglyEmphasized }
            text += part
        }
    }
}

extension View {
    /// Shows the whole text in a sheet, where the user confirms to copy it.
    func previews(_ snippet: Snippet, isShown: Binding<Bool>, onCopy: @escaping () -> Void = {}) -> some View {
        sheet(isPresented: isShown) { SnippetSheet(snippet: snippet, onCopy: onCopy) }
    }

    /// Turns `isOn` off again after a moment.
    func fades(_ isOn: Binding<Bool>) -> some View {
        task(id: isOn.wrappedValue) {
            guard isOn.wrappedValue else { return }
            try? await Task.sleep(for: .seconds(2.5))
            isOn.wrappedValue = false
        }
    }
}

/// The start of a text on a card. A click shows all of it.
struct SnippetCard: View {
    var snippet: Snippet
    /// How much of the text shows.
    var height: CGFloat = 96
    /// Runs after the user copied it.
    var onCopy: () -> Void = {}
    @State private var isShown = false
    @State private var isCopied = false
    @State private var isPointed = false

    var body: some View {
        Button { isShown = true } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    IconTile(icon: snippet.icon, size: 26)
                    Text(snippet.title).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCopied ? AnyShapeStyle(Color.passed) : isPointed ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .padding(12)
                // Over nothing, because a long line would make the card wider.
                Color.clear.frame(height: height)
                    .overlay(alignment: .topLeading) {
                        Text(snippet.code.highlighted).font(.system(size: 10, design: .monospaced)).lineSpacing(2)
                            .fixedSize().padding(.horizontal, 12).padding(.top, 10)
                            .frame(height: height, alignment: .topLeading)
                            
                    }
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
                    .background(Color.code, in: .rect).clipped().accessibilityHidden(true)
            }
            .modifier(Surface(border: isPointed ? .accentColor : nil))
            .contentShape(.rect(cornerRadius: Surface.radius))
        }
        .buttonStyle(.plain)
        .onHover { isPointed = $0 }
        .animation(.snappy(duration: 0.15), value: isPointed)
        .help("Show all of it and copy it")
        .accessibilityLabel("\(snippet.title), preview and copy")
        .previews(snippet, isShown: $isShown) {
            isCopied = true
            onCopy()
        }
        .fades($isCopied)
    }
}

/// A button for a short text. A click shows it in a sheet.
struct SnippetButton: View {
    var title: String
    var snippet: Snippet
    @State private var isShown = false
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copied" : title, systemImage: isCopied ? "checkmark" : "doc.on.doc") { isShown = true }
            .labelStyle(.titleAndIcon).contentTransition(.symbolEffect(.replace))
            .previews(snippet, isShown: $isShown) { isCopied = true }
            .fades($isCopied)
    }
}

struct SnippetSheet: View {
    let snippet: Snippet
    let onCopy: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(icon: snippet.icon, title: snippet.title, detail: snippet.detail)
            Divider()
            ScrollView {
                CodeLines(code: snippet.code).padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.code, in: .rect)
            .frame(maxHeight: 380).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 8) {
                Text(snippet.code.lines.count == 1 ? "1 line" : "\(snippet.code.lines.count) lines").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Copy", systemImage: "doc.on.doc", action: copy).labelStyle(.titleAndIcon)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 600)
        .buttonBorderShape(.capsule)
    }

    private func copy() {
        Clipboard.put(snippet.code.text)
        onCopy()
        dismiss()
    }
}

/// Code with a number in front of each line. A long line goes on below.
struct CodeLines: View {
    var code: Code

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(code.lines.enumerated()), id: \.offset) { number, line in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    if code.lines.count > 1 {
                        // The last number is the widest one.
                        Text("\(code.lines.count)").hidden().overlay(alignment: .trailing) { Text("\(number + 1)").foregroundStyle(.tertiary).fixedSize() }
                            .fixedSize().accessibilityHidden(true)
                    }
                    Text(line.isEmpty ? AttributedString(" ") : Code.highlighted(line)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum Clipboard {
    static func put(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

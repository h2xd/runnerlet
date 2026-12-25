import RunnerKit
import RunnerWire
import SwiftUI

// What happened after a click, and the button that goes on from there.

/// A few words about how something went.
struct Note: Equatable {
    var text: String
    var isProblem: Bool
    /// What helps. Without a problem, it is what is left to do.
    var remedy: Remedy?

    init(text: String, isProblem: Bool, remedy: Remedy? = nil) { (self.text, self.isProblem, self.remedy) = (text, isProblem, remedy) }
    init(_ text: String) { self.init(text: text, isProblem: false) }
    init(_ done: Done) { self.init(text: done.message, isProblem: false, remedy: done.remedy) }
    /// Why a change did not go through.
    init(_ error: any Error) { self.init(text: error.sentence, isProblem: true, remedy: (error as? RequestError)?.remedy) }
    init(notLoaded error: RequestError) { self.init(text: error.sentenceForReading, isProblem: true, remedy: error.remedy) }
}

extension Error {
    /// What to tell the user. The runner explains its refusals itself.
    var sentence: String { (self as? RequestError)?.sentence ?? (self as? Invitation.Problem)?.sentence ?? localizedDescription }
}

/// A note, with the button that helps and room for more.
struct NoteRow<Actions: View>: View {
    var note: Note
    /// Puts the buttons below the words.
    var isNarrow = false
    @ViewBuilder var actions: Actions

    init(note: Note, isNarrow: Bool = false, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        (self.note, self.isNarrow, self.actions) = (note, isNarrow, actions())
    }

    var body: some View {
        if isNarrow {
            VStack(alignment: .leading, spacing: 10) {
                words
                if hasButtons { HStack(spacing: 8) { Spacer(minLength: 0); buttons } }
            }
        } else {
            HStack(spacing: 12) {
                words
                if hasButtons {
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
    }

    private var hasButtons: Bool { note.remedy != nil || Actions.self != EmptyView.self }

    private var buttons: some View {
        HStack(spacing: 8) {
            if let remedy = note.remedy { RemedyButton(remedy: remedy) }
            actions
        }
        .buttonStyle(.bordered).controlSize(.small).fixedSize()
    }

    private var words: some View {
        Label {
            Text(note.text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            let isDone = !note.isProblem && note.remedy == nil
            Image(systemName: isDone ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(note.isProblem ? Color.failed : isDone ? .passed : .attention)
        }
    }
}

/// Goes to the place where the user can solve a problem.
struct RemedyButton: View {
    let remedy: Remedy

    var body: some View {
        switch remedy {
        case .log: OpenLogButton()
        case .containers:
            ActionButton(title: "Start the Service") {
                try await ContainerTool.start()
                return Note("Apple’s container service is on.")
            }
        case .tokens: Link("Open Your Tokens", destination: GitHubPage.tokens)
        case .github(let path): Link("Open on GitHub", destination: GitHubPage.page(at: path))
        }
    }
}

extension View {
    /// Says next to a control how it went. A click anywhere closes it.
    func tells(_ note: Binding<Note?>) -> some View {
        popover(isPresented: Binding(get: { note.wrappedValue != nil }, set: { if !$0 { note.wrappedValue = nil } }), arrowEdge: .bottom) {
            if let words = note.wrappedValue { NoteRow(note: words, isNarrow: true).padding(12).frame(maxWidth: 300) }
        }
    }
}

/// What went wrong, below the fields of a sheet.
struct ProblemBox<Actions: View>: View {
    var note: Note
    @ViewBuilder var actions: Actions

    init(_ note: Note, @ViewBuilder actions: () -> Actions = { EmptyView() }) { (self.note, self.actions) = (note, actions()) }

    var body: some View {
        NoteRow(note: note) { actions }.font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.failed.opacity(0.1), in: .rect(cornerRadius: 10, style: .continuous))
    }
}

/// What may go wrong with a value that is possible.
struct DoubtRow: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.attention)
        }
    }
}

/// Runs one action and shows that it works, and how it went.
struct ActionButton: View {
    var title: String
    var symbol: String?
    var role: ButtonRole?
    /// Takes the note instead of the popover, for a button that may be gone by
    /// then.
    var tell: ((Note?) -> Void)?
    /// Returns what to say, or nil when the page shows the result anyway.
    var action: () async throws -> Note?
    @State private var isWorking = false
    /// Most are done before anybody could see a sign of it.
    @State private var isSlow = false
    @State private var note: Note?

    init(title: String, symbol: String? = nil, role: ButtonRole? = nil, tell: ((Note?) -> Void)? = nil, action: @escaping () async throws -> Note?) {
        (self.title, self.symbol, self.role, self.tell, self.action) = (title, symbol, role, tell, action)
    }

    var body: some View {
        Button(role: role, action: run) {
            Group { if let symbol { Label(title, systemImage: symbol) } else { Text(title) } }
                .opacity(isSlow ? 0 : 1)
                .overlay { if isSlow { ProgressView().controlSize(.small).scaleEffect(0.8) } }
        }
        .disabled(isWorking)
        .accessibilityValue(isWorking ? "Working" : "")
        .tells($note)
    }

    private func run() {
        isWorking = true
        let sign = later(.milliseconds(250)) { isSlow = true }
        Task {
            var result: Note?
            do { result = try await action() } catch { result = Note(error) }
            sign.cancel()
            (isWorking, isSlow) = (false, false)
            if let tell { tell(result) } else { note = result }
        }
    }
}

/// Acts after a while, unless it is cancelled before that.
func later(_ wait: Duration, _ act: @escaping () -> Void) -> Task<Void, Never> {
    Task {
        try? await Task.sleep(for: wait)
        if !Task.isCancelled { act() }
    }
}

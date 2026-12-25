import RunnerKit
import RunnerWire
import SwiftUI

extension View {
    /// Asks the runner, and again when one of the topics changed `every`
    /// times. A new `attempt` asks once more. An answer that comes after the
    /// question changed is not taken.
    func loads<Answer>(
        from link: MachineLink, _ call: EngineCall<Answer>, topics: [Topic] = [], every: Int = 1, attempt: Int = 0,
        take: @escaping (Result<Answer, RequestError>) -> Void
    ) -> some View {
        let changes = topics.map { (link.changes[$0] ?? 0) / every }
        return task(id: LoadReason(isOnline: link.isOnline, request: call.request, changes: changes, attempt: attempt)) {
            let answer = await link.result(of: call)
            if !Task.isCancelled { take(answer) }
        }
    }

    /// The same for a view that can do without the answer.
    func loads<Answer>(_ answer: Binding<Answer?>, from link: MachineLink, _ call: EngineCall<Answer>, topics: [Topic] = []) -> some View {
        loads(from: link, call, topics: topics) { if case .success(let value) = $0 { answer.wrappedValue = value } }
    }
}

extension MachineLink {
    func result<Answer>(of call: EngineCall<Answer>) async -> Result<Answer, RequestError> {
        do throws(RequestError) { return .success(try await ask(call)) } catch { return .failure(error) }
    }
}

private struct LoadReason: Equatable {
    var isOnline: Bool
    var request: EngineRequest
    var changes: [Int]
    var attempt: Int
}

/// A way on that is not another try.
struct WayOut {
    var title: String
    var go: () -> Void
}

/// Shows an answer of the runner, and what is wrong when there is none. The
/// old answer stays until the new one is there.
struct FromRunner<Answer: Codable & Sendable, Content: View>: View {
    let link: MachineLink
    let call: EngineCall<Answer>
    var topics: [Topic] = []
    var every = 1
    /// A new one loads the answer again, for example after the user saved.
    var version = 0
    /// Fills the page while there is no answer.
    var isPage = false
    var wayOut: WayOut?
    @ViewBuilder let content: (Answer) -> Content
    @State private var answer: (value: Answer, request: EngineRequest)?
    @State private var problem: RequestError?
    @State private var attempt = 0

    var body: some View {
        ZStack {
            // An old answer to another question does not hide what is wrong now.
            if let answer, problem == nil || answer.request == call.request {
                // Until the new one is there, it answers another question.
                let isOld = answer.request != call.request
                content(answer.value).opacity(isOld ? 0.4 : 1).allowsHitTesting(!isOld).animation(.easeOut(duration: 0.15).delay(isOld ? 0.2 : 0), value: isOld)
            } else if let problem {
                if isPage { missing(problem).wholePage() } else { missing(problem) }
            } else if isPage {
                Waiting(wayOut: wayOut).wholePage()
            } else {
                Waiting(wayOut: wayOut).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .loads(from: link, call, topics: topics, every: every, attempt: attempt + version) {
            switch $0 {
            case .success(let value): (answer, problem) = ((value, call.request), nil)
            case .failure(let error): problem = error
            }
        }
        .onChange(of: call.request) { problem = nil }
    }

    @ViewBuilder private func missing(_ error: RequestError) -> some View {
        switch (error, isPage) {
        case (.offline, true): ComesLater()
        case (.offline, false): Card { Text(ComesLater.words).foregroundStyle(.secondary) }
        case (_, true):
            EmptyPage(title: "Nothing to show", detail: error.sentenceForReading) { IconTile(icon: .warning, color: .attention, size: 56) } actions: { ways(error) }
        case (_, false):
            Card { NoteRow(note: Note(notLoaded: error)) { ways(error, isInNote: true) } }
        }
    }

    @ViewBuilder private func ways(_ error: RequestError, isInNote: Bool = false) -> some View {
        if !isInNote, let remedy = error.remedy { RemedyButton(remedy: remedy) }
        if let wayOut { Button(wayOut.title, action: wayOut.go) }
        Button("Try Again") { (problem, attempt) = (nil, attempt + 1) }
    }
}

/// While an answer is on its way. Most come at once, so there is nothing to
/// see at first.
struct Waiting: View {
    var words: String?
    var wayOut: WayOut?
    @State private var stage = 0

    var body: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            if let words = stage == 2 ? "This takes longer than usual…" : words { Text(words).foregroundStyle(.secondary) }
            if stage == 2, let wayOut { Button(wayOut.title, action: wayOut.go).buttonStyle(.bordered) }
        }
        .opacity(stage == 0 ? 0 : 1)
        .animation(.easeOut(duration: 0.2), value: stage)
        .task {
            for wait in [Duration.milliseconds(250), .seconds(6)] {
                try? await Task.sleep(for: wait)
                if Task.isCancelled { return }
                stage += 1
            }
        }
    }
}

/// In the place of data that needs the runner. The bar at the top of the
/// window already says why it is missing, and has the button that helps.
private struct ComesLater: View {
    static let words = "Shows up as soon as the runner is back."

    var body: some View {
        EmptyPage(title: "No settings to show", detail: "They are back as soon as the runner is on.") { IconTile(icon: .power, color: .gray, size: 56) } actions: {}
    }
}

/// A form with settings of the runner. Every change is saved at once; the
/// engine says when a value is not possible.
struct RunnerForm<Value: Codable & Equatable & Sendable, Content: View>: View {
    let link: MachineLink
    let settings: EngineCall<Value>
    let save: (Value) -> EngineCall<Done>
    @ViewBuilder let content: (Binding<Value>) -> Content
    @State private var draft: Value?
    @State private var saved: Value?
    @State private var status = Status.quiet
    @State private var isSaving = false

    private enum Status: Equatable {
        case quiet, saving, saved(String), notLoaded(RequestError), notSaved(RequestError)
    }

    var body: some View {
        ZStack {
            if draft != nil {
                form
            } else if !link.isOnline {
                ComesLater().wholePage()
            } else if case .notLoaded = status {
                form
            } else {
                Waiting().wholePage()
            }
        }
        .animation(.snappy, value: status)
        .task(id: link.isOnline) { if draft == saved { await load() } else { await saveDraft() } }
        .task(id: draft) { await saveDraft() }
        .task(id: status) {
            guard case .saved = status else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { status = .quiet }
        }
    }

    private var form: some View {
        Form {
            switch status {
            case .quiet, .saving, .saved, .notLoaded(.offline): EmptyView()
            case .notLoaded(let error):
                Section { NoteRow(note: Note(notLoaded: error)) { Button("Try Again") { Task { await load() } } } }
            case .notSaved(let error):
                Section {
                    NoteRow(note: Note(text: "Not saved. \(error.sentence)", isProblem: true, remedy: error.remedy)) {
                        Button("Undo") { (draft, status) = (saved, .quiet) }
                        // The value itself is fine, only nobody took it.
                        if error == .noAnswer { Button("Try Again") { Task { await saveDraft() } } }
                    }
                }
            }
            if let draft {
                content(Binding(get: { self.draft ?? draft }, set: { self.draft = $0 })).disabled(!link.isOnline)
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem {
                switch status {
                case .saving: ProgressView().controlSize(.small).padding(.horizontal, 6)
                case .saved(let words):
                    Label("Saved", systemImage: "checkmark").labelStyle(.titleAndIcon).font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).help(words)
                case .quiet, .notLoaded, .notSaved: EmptyView()
                }
            }
        }
    }

    private func load() async {
        if case .notLoaded = status { status = .quiet }
        do throws(RequestError) {
            let value = try await link.ask(settings)
            (saved, draft, status) = (value, value, .quiet)
        } catch {
            if saved == nil { status = .notLoaded(error) }
        }
    }

    /// One save after the other, until the runner has what the form shows.
    private func saveDraft() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        while let draft, draft != saved {
            // Most are saved before anybody could see a sign of it.
            let sign = later(.milliseconds(400)) { status = .saving }
            // Goes on when the user leaves the page.
            let answer = await Task { await link.result(of: save(draft)) }.value
            sign.cancel()
            switch answer {
            case .success(let done): (saved, status) = (draft, .saved(done.message))
            case .failure(let error): if self.draft == draft { return status = .notSaved(error) }
            }
        }
        // The user typed the old value again.
        switch status {
        case .saving, .notSaved: status = .quiet
        case .quiet, .saved, .notLoaded: break
        }
    }
}

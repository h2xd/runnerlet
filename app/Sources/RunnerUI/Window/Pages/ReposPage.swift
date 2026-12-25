import RunnerKit
import RunnerWire
import SwiftUI

/// The repositories that send jobs here, and the tokens that log in for them.
struct ReposPage: View {
    let link: MachineLink
    let model: AppModel
    @State private var editedRepo: RepoDraft?
    @State private var addsRepos = false
    @State private var addsToken = false
    /// Counts the saves, so that both lists load again.
    @State private var version = 0

    var body: some View {
        FromRunner(link: link, call: .tokens, topics: [.problems], version: version, isPage: true) { tokens in
            FromRunner(link: link, call: .images, topics: [.build], isPage: true) { images in
                page(tokens.tokens, images.images)
            }
        }
    }

    private func page(_ tokens: [Token], _ images: [RunnerImage]) -> some View {
        FromRunner(link: link, call: .repos, topics: [.state], version: version, isPage: true) { repos in
            Group {
                if tokens.isEmpty, repos.repos.isEmpty { start.disabled(!link.isOnline) } else { form(tokens, images, repos.repos) }
            }
            .sheet(item: $editedRepo) { RepoSheet(link: link, draft: $0, tokens: tokens, images: images) { version += 1 } }
            .sheet(isPresented: $addsRepos) {
                AddReposSheet(link: link, tokens: tokens, images: images, added: repos.repos.map(\.fullName), like: repos.repos.last?.settings) { version += 1 }
            }
            .sheet(isPresented: $addsToken) { TokenSheet(link: link) { version += 1 } }
            .onChange(of: model.errand) { if model.errand == nil { version += 1 } }
        }
    }

    private func form(_ tokens: [Token], _ images: [RunnerImage], _ repos: [Repo]) -> some View {
        let refused = link.snapshot?.problems.filter { $0.kind == .repoRefused } ?? []
        return Form {
            Group {
                if tokens.isEmpty || repos.isEmpty {
                    Section { nextStep(tokens).padding(.vertical, 4) }
                }
                if !refused.isEmpty {
                    Section {
                        ForEach(refused) { problem in
                            NoteRow(note: Note(text: problem.text, isProblem: true, remedy: .tokens)) {
                                if let repo = repos.first(where: { $0.id == problem.about }) {
                                    Button("Edit…") { editedRepo = RepoDraft(repo: repo, settings: repo.settings) }
                                }
                            }
                        }
                    }
                }
                if !repos.isEmpty {
                    Section {
                        ForEach(repos) { repo in row(repo, tokens, images) }
                        if !tokens.isEmpty { AddButton("Add Repositories…") { addsRepos = true } }
                    } footer: {
                        Text("Jobs with the label in “runs-on” run on this Mac.")
                    }
                }
                if !tokens.isEmpty {
                    Section {
                        ForEach(tokens) { token in row(token) }
                        AddButton("Add Token…") { addsToken = true }
                    } header: {
                        Text("GitHub tokens")
                    } footer: {
                        Text("The tokens are in the macOS keychain. Other apps cannot read them without your password, and this app never shows them again.")
                    }
                }
            }
            .disabled(!link.isOnline)
        }
        .formStyle(.grouped)
    }

    private var start: some View {
        EmptyPage(title: "Start with a GitHub token", detail: "This Mac asks GitHub for jobs with it. The setup shows you how.") {
            IconTile(icon: .key, size: 56)
        } actions: {
            Button("Continue Setup…") { model.errand = .setUp }.buttonStyle(.borderedProminent)
            Button("Add Token…") { addsToken = true }
        }
    }

    /// What is missing before the next job can come.
    private func nextStep(_ tokens: [Token]) -> some View {
        let needsToken = tokens.isEmpty
        return Notice(
            title: needsToken ? "Add a GitHub token" : "Now add a repository",
            detail: needsToken ? "This Mac asks GitHub for the jobs of these repositories with it."
                : "Its jobs run on this Mac when their “runs-on” has the label that you pick."
        ) {
            IconTile(icon: needsToken ? .key : .repo, size: 38)
        } actions: {
            Button(needsToken ? "Add Token…" : "Add Repositories…") { if needsToken { addsToken = true } else { addsRepos = true } }.buttonStyle(.bordered)
            Button("Continue Setup…") { model.errand = .setUp }.buttonStyle(.borderedProminent)
        }
    }

    private func row(_ repo: Repo, _ tokens: [Token], _ images: [RunnerImage]) -> some View {
        let settings = repo.settings
        let token = tokens.first { $0.id == settings.tokenId }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(repo.fullName).lineLimit(1).truncationMode(.middle)
                    if repo.audience == .anyone || repo.audience == .approved { VisibilityTag(isPrivate: false) }
                }
                HStack(spacing: 6) {
                    Text(settings.label).font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 4, style: .continuous))
                    if let image = images.first(where: { $0.id == settings.imageId }) {
                        fact(image.recipe.name, .images).accessibilityLabel("Image \(image.recipe.name)")
                    }
                    if let token {
                        fact(token.name, .key).accessibilityLabel("Token \(token.name)")
                    } else {
                        Text("No token").foregroundStyle(Color.failed)
                    }
                }
                .font(.subheadline).lineLimit(1)
            }
            Spacer(minLength: 12)
            Button(token == nil ? "Pick Token…" : "Edit…") {
                if tokens.isEmpty { addsToken = true } else { editedRepo = RepoDraft(repo: repo, settings: settings) }
            }
            .buttonStyle(.bordered).controlSize(.small)
            SavingToggle(isOn: settings.enabled) { isOn in
                var changed = settings
                changed.enabled = isOn
                _ = try await link.ask(.updateRepo(repo.id, changed))
                version += 1
            }
            .accessibilityLabel("Take jobs from \(settings.name)")
        }
    }

    private func fact(_ words: String, _ icon: Icon) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon.symbol).font(.system(size: 9))
            Text(words)
        }
        .foregroundStyle(.secondary).accessibilityElement()
    }

    private func row(_ token: Token) -> some View {
        HStack(spacing: 12) {
            Image(systemName: token.sign.symbol).font(.system(size: 15)).foregroundStyle(token.sign.color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(token.name).font(.body).lineLimit(1)
                Text(token.words).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            ActionButton(title: "Check") {
                let check = try await link.ask(.checkToken(token.id))
                version += 1
                return Note(text: check.message, isProblem: !check.accepted)
            }
            let renew = Button("Renew…") { model.errand = .renewToken(token.id) }
            if token.lastStatus == .rejected { renew.buttonStyle(.borderedProminent) } else { renew }
        }
        .buttonStyle(.bordered).controlSize(.small)
    }
}

/// A switch that turns back and says why when the runner refuses.
private struct SavingToggle: View {
    var isOn: Bool
    var save: (Bool) async throws -> Void
    @State private var wanted: Bool?
    @State private var problem: Note?

    var body: some View {
        Toggle("", isOn: Binding(get: { wanted ?? isOn }, set: { value in
            wanted = value
            Task {
                do { try await save(value) } catch { (wanted, problem) = (nil, Note(error)) }
            }
        }))
        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
        .onChange(of: isOn) { wanted = nil }
        .tells($problem)
    }
}

private extension Token {
    var sign: (symbol: String, color: Color) {
        if lastStatus == .rejected { return ("xmark.seal.fill", .failed) }
        if let expiresAt, expiresAt.timeIntervalSinceNow < 14 * 86_400 { return ("exclamationmark.triangle.fill", .attention) }
        return lastStatus == .ok ? ("checkmark.seal.fill", .passed) : ("questionmark.circle.fill", .secondary)
    }

    var words: String {
        let state = if lastStatus == .rejected {
            "GitHub refused it"
        } else if let expiresAt {
            expiresAt < .now ? "Expired" : "Expires \(expiresAt.formatted(.dateTime.day().month(.abbreviated).year().locale(Format.locale)))"
        } else {
            lastStatus == .ok ? "Never expires" : "Not checked yet"
        }
        let users = usedBy.isEmpty ? "not in use" : usedBy.count == 1 ? "used by \(usedBy[0].repoName)" : "used by \(usedBy.count) repositories"
        return "\(state), \(users)"
    }
}

// MARK: Sheets

struct RepoDraft: Identifiable {
    var repo: Repo
    var settings: RepoSettings
    var id: Repo.ID { repo.id }
}

/// Changes a repository that this Mac has already.
struct RepoSheet: View {
    let link: MachineLink
    @State var draft: RepoDraft
    let tokens: [Token]
    let images: [RunnerImage]
    let onChange: () -> Void

    var body: some View {
        EditSheet(
            icon: .repo, title: "\(draft.settings.owner)/\(draft.settings.name)", detail: "How its jobs run on this Mac.",
            canSave: !draft.settings.label.isEmpty && tokens.contains { $0.id == draft.settings.tokenId } && images.contains { $0.id == draft.settings.imageId },
            save: {
                _ = try await link.ask(.updateRepo(draft.id, draft.settings))
                onChange()
            },
            delete: {
                _ = try await link.ask(.deleteRepo(draft.id))
                onChange()
            },
            deleteWord: "Remove", deleteQuestion: "Remove \(draft.settings.name)?", deleteDetail: loss,
            instead: isOn ? Instead(title: "Switch Off", act: switchOff) : nil
        ) {
            SheetForm {
                Section {
                    LabelField(label: $draft.settings.label)
                    TokenPicker(selection: $draft.settings.tokenId, tokens: tokens)
                    ImagePicker(selection: $draft.settings.imageId, images: images)
                    if draft.repo.audience == .anyone || draft.repo.audience == .approved {
                        ForkRow(link: link, repo: draft.repo) {
                            draft.repo.audience = .approved
                            onChange()
                        }
                    }
                    SettingRow("Time to finish", "How long a running job may go on when the runner stops.") {
                        NumberStepper(title: "Time to finish", value: $draft.settings.drainMinutes, range: 1...360, step: draft.settings.drainMinutes < 10 ? 1 : 5) { "\($0) min" }
                    }
                }
            }
        }
    }

    private var isOn: Bool { draft.repo.settings.enabled }

    private var loss: String {
        "This Mac takes no more jobs from it, and its old jobs leave the list." + (isOn ? " To keep them, switch the repository off instead." : "")
    }

    private func switchOff() async throws {
        var settings = draft.repo.settings
        settings.enabled = false
        _ = try await link.ask(.updateRepo(draft.id, settings))
        onChange()
    }
}

/// Adds repositories that a token reaches.
struct AddReposSheet: View {
    let link: MachineLink
    let tokens: [Token]
    let images: [RunnerImage]
    /// "owner/name" of those that are there already.
    let added: [String]
    let onChange: () -> Void
    @State private var chosen: [String] = []
    /// Of all new ones. They start out like the last repository.
    @State private var settings: RepoSettings

    init(link: MachineLink, tokens: [Token], images: [RunnerImage], added: [String], like last: RepoSettings?, onChange: @escaping () -> Void) {
        (self.link, self.tokens, self.images, self.added, self.onChange) = (link, tokens, images, added, onChange)
        _settings = State(initialValue: RepoSettings(
            label: last?.label ?? "mac-mini", tokenId: last?.tokenId ?? tokens.first?.id ?? 0, imageId: last?.imageId ?? images.first?.id ?? 0))
    }

    var body: some View {
        EditSheet(
            icon: .repo, title: "Add Repositories", detail: "Their jobs run on this Mac.",
            canSave: !chosen.isEmpty && !settings.label.isEmpty, saveTitle: chosen.count > 1 ? "Add \(chosen.count)" : "Add", save: save, deleteQuestion: ""
        ) {
            RepoPicker(link: link, token: settings.tokenId, added: added, chosen: $chosen).id(settings.tokenId)
            SheetForm {
                Section {
                    LabelField(label: $settings.label)
                    if tokens.count > 1 { TokenPicker(selection: $settings.tokenId, tokens: tokens) }
                    if images.count > 1 { ImagePicker(selection: $settings.imageId, images: images) }
                }
            }
        }
    }

    private func save() async throws {
        // Also after a problem in the middle, as some are there by then.
        defer { onChange() }
        for name in chosen {
            guard let parts = RepoName(name) else { continue }
            try Task.checkCancellation()
            (settings.owner, settings.name) = (parts.owner, parts.name)
            _ = try await link.ask(.addRepo(settings))
            chosen.removeAll { $0 == name }
        }
    }
}

private struct TokenPicker: View {
    @Binding var selection: Int64
    var tokens: [Token]

    var body: some View {
        Picker("Token", selection: $selection) {
            if !tokens.contains(where: { $0.id == selection }) { Text("Pick one").tag(selection) }
            ForEach(tokens) { Text($0.name).tag($0.id) }
        }
    }
}

private struct ImagePicker: View {
    @Binding var selection: Int64
    var images: [RunnerImage]

    var body: some View {
        Picker(selection: $selection) {
            if !images.contains(where: { $0.id == selection }) { Text("Pick one").tag(selection) }
            ForEach(images) { Text($0.recipe.name).tag($0.id) }
        } label: {
            Text("Image")
            Text("What the jobs start from. A workflow can ask for another one.")
        }
    }
}

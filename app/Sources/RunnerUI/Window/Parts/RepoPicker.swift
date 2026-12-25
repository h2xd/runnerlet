import RunnerKit
import RunnerWire
import SwiftUI

/// The repositories that a token reaches, to pick from. One that is not in
/// the list can be typed in.
struct RepoPicker: View {
    let link: MachineLink
    let token: Token.ID
    /// "owner/name" of those that this Mac has already.
    var added: [String]
    /// Those of them that GitHub says no to.
    var refused: [String] = []
    /// Takes a refused one off this Mac.
    var remove: (String) async throws -> Void = { _ in }
    /// "owner/name" of the new ones.
    @Binding var chosen: [String]
    /// The most that the list takes. Half a row shows that there are more.
    var height: CGFloat = 192
    @State private var found: ReachableRepos?
    @State private var problem: RequestError?
    @State private var attempt = 0
    /// The attempt that ended last.
    @State private var ended = -1
    @State private var search = ""

    var body: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Search", text: $search, prompt: Text("Search, or paste owner/name")).textFieldStyle(.plain).labelsHidden()
                        .onSubmit { if let typed { choose(typed) } }
                    if found != nil, ended != attempt {
                        ProgressView().controlSize(.small).scaleEffect(0.8)
                    } else {
                        Button("Load Again", systemImage: "arrow.clockwise") { attempt += 1 }.labelStyle(.iconOnly).buttonStyle(.plain)
                            .foregroundStyle(.secondary).help("Load the list again")
                    }
                }
                .padding(.horizontal, Rows<EmptyView>.inset).frame(height: 38)
                RowLine()
                if let problem, found != nil {
                    NoteRow(note: Note(notLoaded: problem)).font(.subheadline).rowRoom(8)
                    RowLine()
                }
                list.frame(height: listHeight).animation(.smooth(duration: 0.25), value: listHeight)
            }
        }
        .loads(from: link, .reachableRepos(of: token), attempt: attempt) {
            switch $0 {
            case .success(let list): (found, problem) = (list, nil)
            case .failure(let error): problem = error
            }
            ended = attempt
        }
    }

    /// Goes by all rows, so that nothing jumps while the user searches.
    private var listHeight: CGFloat {
        found == nil || all.isEmpty ? min(height, 140) : min(height, CGFloat(max(all.count, 3)) * 35 + CGFloat(refused.count) * 14)
    }

    @ViewBuilder private var list: some View {
        let rows = rows
        if !rows.isEmpty {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { repo in
                        if repo.id != rows.first?.id { RowLine(indent: 28) }
                        if refused.contains(where: { $0.isSame(as: repo.name) }) { refusedRow(repo.name) } else { row(repo) }
                    }
                }
            }
        } else if let problem, found == nil {
            message(problem.sentenceForReading) {
                HStack(spacing: 8) {
                    if let remedy = problem.remedy { RemedyButton(remedy: remedy) }
                    Button("Try Again") { (self.problem, attempt) = (nil, attempt + 1) }
                }
            }
        } else if found == nil {
            Waiting(words: "Asking GitHub…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if search.isEmpty {
            message("The token reaches no repository. Edit it on GitHub, pick some under “Repository access”, and load the list again.") {
                Link("Open Your Tokens", destination: GitHubPage.tokens)
            }
        } else {
            message("No match. Type the full name, like octocat/hello-world, to add it anyway.") { EmptyView() }
        }
    }

    private func message(_ words: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 10) {
            Text(words).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            action().buttonStyle(.bordered)
        }
        .padding(.horizontal, 32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ repo: ReachableRepos.Repo) -> some View {
        let isAdded = added.contains { $0.isSame(as: repo.name) }
        let isChosen = chosen.contains { $0.isSame(as: repo.name) }
        return Button { if !isAdded { choose(repo) } } label: {
            HStack(spacing: 10) {
                Image(systemName: isAdded || isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                    .foregroundStyle(isAdded ? AnyShapeStyle(Color.passed) : isChosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                words(repo.name)
                Spacer(minLength: 8)
                if isAdded { Text("Added").font(.subheadline).foregroundStyle(.secondary) }
                if known(repo) { VisibilityTag(isPrivate: repo.isPrivate) }
            }
            .padding(.horizontal, Rows<EmptyView>.inset).frame(height: 34).contentShape(.rect)
        }
        .buttonStyle(RowButton()).allowsHitTesting(!isAdded)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func words(_ name: String) -> some View {
        let parts = name.split(separator: "/", maxSplits: 1).map(String.init)
        return HStack(spacing: 0) {
            Text("\(parts.first ?? "")/").foregroundStyle(.secondary)
            Text(parts.dropFirst().first ?? "").fontWeight(.medium)
        }
        .lineLimit(1)
    }

    private func refusedRow(_ name: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Color.failed).accessibilityLabel("Refused")
            VStack(alignment: .leading, spacing: 1) {
                words(name)
                Text("GitHub does not find it. Check its name, and what the token may reach.").font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            ActionButton(title: "Remove") {
                try await remove(name)
                return nil
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .rowRoom(8).background(Color.failed.opacity(0.08))
    }

    private func choose(_ repo: ReachableRepos.Repo) {
        if let place = chosen.firstIndex(where: { $0.isSame(as: repo.name) }) { chosen.remove(at: place); return }
        chosen.append(repo.name)
        if typed == repo { search = "" }
    }

    /// Whether GitHub said who can see it.
    private func known(_ repo: ReachableRepos.Repo) -> Bool { found?.repos.contains(repo) == true }

    /// What the user wrote, when it is a full name that is not in the list.
    private var typed: ReachableRepos.Repo? {
        guard let name = RepoName(search).map({ "\($0.owner)/\($0.name)" }), !all.contains(where: { $0.name.isSame(as: name) }) else { return nil }
        return ReachableRepos.Repo(name: name, isPrivate: false)
    }

    /// Those that are chosen but not in the answer of GitHub come first.
    private var all: [ReachableRepos.Repo] {
        let found = found?.repos ?? []
        let others = (chosen + added).filter { name in !found.contains { $0.name.isSame(as: name) } }
        return others.map { .init(name: $0, isPrivate: false) } + found
    }

    private var rows: [ReachableRepos.Repo] {
        let words = RepoName(search).map { "\($0.owner)/\($0.name)" } ?? search.trimmingCharacters(in: .whitespaces)
        return (typed.map { [$0] } ?? []) + (words.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(words) })
    }
}

private extension String {
    /// GitHub does not tell large and small letters apart in names.
    func isSame(as name: String) -> Bool { caseInsensitiveCompare(name) == .orderedSame }
}

/// Whether everybody can see a repository.
struct VisibilityTag: View {
    var isPrivate: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isPrivate ? "lock.fill" : "globe").font(.system(size: 9, weight: .semibold))
            Text(isPrivate ? "Private" : "Public")
        }
        .font(.caption.weight(.medium)).foregroundStyle(isPrivate ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.running))
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(isPrivate ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(Color.running.opacity(0.14)), in: .capsule)
        .fixedSize()
    }
}

/// The word behind `runs-on`, with the line that it makes.
struct LabelField: View {
    @Binding var label: String
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Label")
                    Text("A job with this line runs on this Mac.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    Text("runs-on: ").foregroundStyle(Code.Piece.Kind.key.color)
                    TextField("Label", text: $label, prompt: Text("mac-mini")).textFieldStyle(.plain).labelsHidden().focused($isFocused)
                        .foregroundStyle(Code.Piece.Kind.string.color)
                        .onChange(of: label) { if label != LabelText.cleaned(label) { label = LabelText.cleaned(label) } }
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9).frame(width: InputField.width, height: 28)
                .modifier(FieldFrame(isFocused: isFocused, fill: .code))
            }
            if let doubt = LabelText.doubt(label) {
                DoubtRow(doubt).font(.subheadline)
            }
        }
    }
}

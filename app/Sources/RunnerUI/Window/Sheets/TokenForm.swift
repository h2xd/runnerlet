import RunnerKit
import RunnerWire
import SwiftUI

/// Where a token comes from, and the field for it.
struct TokenForm: View {
    /// Nil for a new token.
    var renewed: Token?
    @Binding var secret: String
    /// Whether GitHub said no to the one that is saved.
    var isRefused = false

    var body: some View {
        Rows(indent: 34) {
            if renewed != nil {
                NumberedRow(1, "Open the token on GitHub", "Pick it in the list, then press “Regenerate token”. Its permissions stay as they are.") {
                    open("Open GitHub", GitHubPage.tokens)
                }
            } else {
                NumberedRow(1, "Open the form on GitHub", "Name, 90 days and permissions are filled in already.") {
                    open("Open GitHub", GitHubPage.newToken)
                }
                NumberedRow(2, "Pick your repositories", "Under “Repository access”, take “Only select repositories”. For those of an organization, pick it as the resource owner first. Then press “Generate token”.")
            }
            NumberedRow(renewed == nil ? 3 : 2, "Paste the token here", "GitHub shows it only once, so copy it right away.") { } below: {
                SecretField(prompt: "github_pat_…", text: $secret)
                if let doubt = TokenText.doubt(secret) {
                    DoubtRow(doubt).font(.subheadline)
                } else if isRefused, secret.isEmpty {
                    NoteRow(note: Note(text: "GitHub refused the last one. Copy it again, or make a new one.", isProblem: true)).font(.subheadline)
                }
                KeychainHint()
            }
        }
    }

    @ViewBuilder private func open(_ title: String, _ page: URL) -> some View {
        let link = Link(destination: page) { Label(title, systemImage: "arrow.up.right").labelStyle(TrailingIcon()) }
        if secret.isEmpty { link.buttonStyle(.borderedProminent) } else { link.buttonStyle(.bordered) }
    }
}

/// The arrow that says "in your browser" stands behind the words.
struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon.font(.system(size: 10, weight: .semibold))
        }
    }
}

/// A field for a secret. It shows dots, and nobody can copy it out again.
struct SecretField: View {
    var prompt: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityHidden(true)
            SecureField("Token", text: $text, prompt: Text(prompt)).textFieldStyle(.plain).labelsHidden()
                .font(.system(size: 13, design: .monospaced)).focused($isFocused)
                .onChange(of: text) { if text != TokenText.cleaned(text) { text = TokenText.cleaned(text) } }
            if text.isEmpty {
                PasteButton(payloadType: String.self) { text = TokenText.cleaned($0.first ?? "") }.controlSize(.small)
            } else {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: 34)
        .modifier(FieldFrame(isFocused: isFocused))
    }
}

/// What the token may do, and why it has to.
struct TokenPermissions: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("Administration", "Read and write", "Registers a runner for each job. GitHub has no smaller permission for that, and it also covers the settings of the repository. So pick only repositories that run here.")
            row("Actions", "Read and write", "Finds the jobs that wait, reads how they ended, and stops one when you say so.")
            row("Metadata", "Read-only", "GitHub adds this to every token.")
        }
        .font(.subheadline)
    }

    private func row(_ name: String, _ level: String, _ why: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium)
                Text(level).foregroundStyle(.secondary)
            }
            .frame(width: 104, alignment: .leading)
            Text(why).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Adds a token, or puts a new secret in the place of an old one.
struct TokenSheet: View {
    let link: MachineLink
    /// The one that gets a new secret. Nil adds one.
    var token: Token?
    var onChange: () -> Void = {}
    @State private var name = "GitHub"
    @State private var secret = ""
    /// A new token that GitHub refused is saved already. The next try
    /// replaces it.
    @State private var saved: Token.ID?

    var body: some View {
        EditSheet(
            icon: .key, title: token.map { "Renew “\($0.name)”" } ?? "Add Token",
            detail: token == nil ? "It lets this Mac ask GitHub for jobs." : "The new one takes its place everywhere. Running jobs go on.",
            canSave: !secret.isEmpty && !name.isEmpty, saveTitle: "Check and Save",
            save: {
                let check = try await link.ask((token?.id ?? saved).map { .replaceToken($0, secret: secret) } ?? .addToken(TokenDraft(name: name, secret: secret)))
                saved = check.id
                onChange()
                if !check.accepted { throw RequestError.refused(check.message, nil) }
            },
            delete: token.map { token in
                {
                    _ = try await link.ask(.deleteToken(token.id))
                    onChange()
                }
            },
            deleteQuestion: "Delete the token “\(token?.name ?? "")” from this Mac? On GitHub it stays until you delete it there."
        ) {
            VStack(alignment: .leading, spacing: 14) {
                TokenForm(renewed: token, secret: $secret)
                if token == nil {
                    SheetForm {
                        SettingRow("Name", "Only for you, to tell your tokens apart.") { InputField(title: "Name", prompt: "work", text: $name) }
                    }
                }
            }
        }
    }
}

/// Finds the token first, because another window or process asked for it.
struct RenewTokenSheet: View {
    let link: MachineLink
    let id: Token.ID
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FromRunner(link: link, call: .tokens, wayOut: WayOut(title: "Close") { dismiss() }) { list in
            if let token = list.tokens.first(where: { $0.id == id }) {
                TokenSheet(link: link, token: token)
            } else {
                EmptyPage(title: "This token is gone", detail: "Somebody deleted it in the meantime.") { IconTile(icon: .key, color: .attention, size: 56) } actions: {
                    Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
                }
                .frame(width: EditSheet<EmptyView>.width)
            }
        }
        .covered(by: link, model: model) { dismiss() }
        .frame(minWidth: EditSheet<EmptyView>.width, minHeight: 200)
    }
}

struct KeychainHint: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "lock.fill").font(.system(size: 10)).accessibilityHidden(true)
            Text("Kept in the macOS keychain. Other apps cannot read it without your password.").fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline).foregroundStyle(.secondary)
    }
}

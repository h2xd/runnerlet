import RunnerKit
import RunnerWire
import SwiftUI

/// What to know about public repositories. GitHub gives the same advice.
struct PublicNote: View {
    /// For a row of a form, which has its own card.
    var isPlain = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(icon: .globe, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("Made for private repositories").fontWeight(.medium)
                Text("Public ones work too. Let GitHub ask you before code from outside runs here.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            PublicGuideButton().buttonStyle(.bordered).fixedSize()
        }
        .padding(.horizontal, isPlain ? 0 : Rows<EmptyView>.inset).padding(.vertical, isPlain ? 0 : 11)
        .background(isPlain ? AnyShapeStyle(.clear) : AnyShapeStyle(Color.card), in: .rect(cornerRadius: Surface.radius, style: .continuous))
    }
}

struct PublicGuideButton: View {
    var title = "How It Works"
    /// "owner/name", for links that lead to its settings.
    var repo: String?
    @State private var isOpen = false

    var body: some View {
        Button(title) { isOpen = true }.popover(isPresented: $isOpen, arrowEdge: .bottom) { PublicGuide(repo: repo) }
    }
}

/// How to keep strangers from running code on this Mac.
struct PublicGuide: View {
    var repo: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Public repositories").font(.headline)
                Text("Anybody can open a pull request there. These settings of GitHub decide whose code runs.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Rows<EmptyView>.inset).padding(.top, 14).padding(.bottom, 6)
            NumberedRow(1, "Let GitHub ask you first", "Settings, Actions, General: “Require approval for all external contributors”. The button “Require Approval” in this app sets it for you.") {
                if let repo { Link("Open", destination: GitHubPage.actionSettings(of: repo)).buttonStyle(.bordered).controlSize(.small) }
            }
            RowLine(indent: 34)
            NumberedRow(2, "Look before you approve", "Read what the pull request changes in “.github/workflows”, and in the scripts that a job starts. Then approve the run.")
            RowLine(indent: 34)
            NumberedRow(3, "Or accept no pull requests from outside", "Settings, General, Pull requests: “Collaborators only”.") {
                if let repo { Link("Open", destination: GitHubPage.settings(of: repo)).buttonStyle(.bordered).controlSize(.small) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("This Mac adds a second lock. It leaves jobs from forks on GitHub until step 1 is done, and never runs “pull_request_target” for a fork, because GitHub does not ask about that one.")
                Text("A job runs in a small Linux that is deleted after it, but it can use your network. That is why GitHub advises against own runners for public repositories.")
                HStack(spacing: 14) {
                    Link("Approving runs", destination: GitHubPage.approvals)
                    Link("Advice of GitHub", destination: GitHubPage.security)
                }
                .padding(.top, 2)
            }
            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Rows<EmptyView>.inset).padding(.vertical, 12)
        }
        .frame(width: 440)
    }
}

/// What this Mac does with pull requests from forks of a public repository.
struct ForkRow: View {
    let link: MachineLink
    let repo: Repo
    let onChange: () -> Void

    var body: some View {
        let isApproved = repo.audience == .approved
        SettingRow(
            "Pull requests from forks",
            isApproved ? "GitHub asks you about each one. After your yes, it runs here." : "They stay on GitHub until it asks you about each one."
        ) {
            if isApproved {
                PublicGuideButton(repo: repo.fullName)
            } else {
                HStack(spacing: 8) {
                    PublicGuideButton(repo: repo.fullName)
                    ActionButton(title: "Require Approval") {
                        _ = try await link.ask(.requireApproval(in: repo.id))
                        onChange()
                        return nil
                    }
                }
            }
        }
    }
}

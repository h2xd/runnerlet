import RunnerKit
import SwiftUI

struct AboutPage: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                    Text("Runnerlet").font(.title.weight(.semibold))
                    Text("Version \(model.version)").foregroundStyle(.secondary).textSelection(.enabled)
                    Text("A self-hosted GitHub Actions runner for Mac. It runs every job in a fresh Linux VM.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18)
            }
            Section {
                LinkRow(title: "What’s New", detail: "What this version brings, and newer ones.", url: GitHubPage.release(model.version))
            }
            Section {
                PublicNote(isPlain: true).padding(.vertical, 4)
            }
            Section("Ideas and bugs") {
                LinkRow(title: "Suggest a Feature", detail: "What should Runnerlet do next?", url: GitHubPage.newFeature)
                LinkRow(
                    title: "Report a Problem", detail: "The form already knows your version and your Mac.",
                    url: GitHubPage.newProblem(version: model.version, mac: ThisMac.summary))
                LinkRow(title: "Discuss a Bigger Idea", detail: "For example jobs for macOS.", url: GitHubPage.ideas)
            }
            Section("Built with") {
                LinkRow(title: "container", detail: "Apple’s tool that starts the VMs.", url: URL(string: "https://github.com/apple/container")!)
                LinkRow(title: "GitHub Actions Runner", detail: "Runs the steps of a job inside the VM.", url: URL(string: "https://github.com/actions/runner")!)
            }
            Section("License") {
                SettingRow("MIT License", "Free to use, change and share.") {
                    if let license = Bundle.main.url(forResource: "License", withExtension: "txt") {
                        Button("Show License") { NSWorkspace.shared.open(license) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

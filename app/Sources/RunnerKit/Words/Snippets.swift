import Foundation
import RunnerWire

// The texts that a user takes along to GitHub or to a coding agent.

/// A small workflow that shows whether all is well. It starts on its own when
/// it is saved, and later from the Actions page.
public enum FirstWorkflow {
    public static let path = ".github/workflows/runnerlet.yml"

    public static func text(label: String) -> String {
        """
        name: Runnerlet smoke test
        on:
          workflow_dispatch:
          push:
            paths: [".github/workflows/**"]
        jobs:
          smoke:
            runs-on: \(label)
            steps:
              - uses: actions/checkout@v5
              - run: uname -srm && nproc && grep MemTotal /proc/meminfo

        """
    }
}

/// The part of a workflow that sends a job to this Mac.
public enum RunsOn {
    public static func text(label: String) -> String {
        """
        jobs:
          build:
            runs-on: \(label)
            steps:
              - uses: actions/checkout@v5

        """
    }
}

/// Tells a coding agent how to move the jobs of a repository to this Mac.
public struct AgentPrompt: Sendable {
    /// "owner/name". Nil for the one that the agent is in.
    public var repo: String?
    public var label: String
    /// The names of the images besides the one of the repository.
    public var otherImages: [String]
    public var cores: Int
    public var memoryMB: Int

    public init(repo: String?, label: String, otherImages: [String] = [], run: RunSettings) {
        (self.repo, self.label, self.otherImages) = (repo, label, otherImages)
        (cores, memoryMB) = (run.cpus, run.memoryMB)
    }

    public var text: String {
        """
        Move the GitHub Actions jobs of \(repo.map { "the repository \($0)" } ?? "this repository") to my own Mac.

        ## The runner
        - My Mac has Apple silicon and runs Runnerlet. A job gets there with `runs-on: \(label)`.
        - Each job starts in a new Linux VM (Debian or Ubuntu, ARM64) with \(Format.cores(Double(cores))) and \(Format.bytes(Int64(memoryMB) << 20)) of RAM. The VM is deleted after the job.
        - The VM has git, curl, jq and unzip. There is no `sudo`, so a job cannot install apt packages. Actions like `actions/setup-node` work.
        - There is no Docker. `services:`, `container:`, `docker build` and Docker actions fail.\(images)

        ## What to do
        1. Check whether the repository is private, for example with `gh repo view --json visibility`. When it is public, tell me first to turn on “Require approval for all external contributors” under Settings, Actions, General. Then wait for my answer. Never use this label in a workflow with `pull_request_target`, `issue_comment` or `workflow_run`.
        2. Add `\(FirstWorkflow.path)` with this content:

        ```yaml
        \(FirstWorkflow.text(label: label))```

        3. Look at the other workflows. Set `runs-on: \(label)` for each job that can run on Linux ARM64 without Docker and `sudo`. Do not touch jobs that need macOS, Windows, x64 or Docker.
        4. List the jobs that stay on GitHub's runners, and say why.
        5. Show me the changes, and ask before you commit or push.

        """
    }

    private var images: String {
        guard let first = otherImages.first else { return "" }
        let names = otherImages.map { "`\($0)`" }.joined(separator: ", ")
        return "\n- More images are ready: \(names). A job picks one with its name behind the label, like `runs-on: \(label)-\(first)`."
    }
}

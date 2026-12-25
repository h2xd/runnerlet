import RunnerKit
import RunnerWire
import SwiftUI

/// The field for a `JobPattern`, and which of the last jobs it finds.
struct PatternRows: View {
    let link: MachineLink
    @Binding var pattern: String
    /// What an empty field does.
    var withoutPattern: String
    /// What stands in the field, also before it is saved.
    @State private var typed = ""
    @State private var page: JobsPage?

    var body: some View {
        SettingRow("Jobs that match", "A regular expression. It searches the repository, the workflow, the job and the branch.") {
            CommitField(title: "Jobs that match", prompt: "nightly|e2e", text: $pattern, typed: $typed).fontDesign(.monospaced)
        }
        .loads($page, from: link, .jobs(JobQuery()), topics: [.jobs])
        PatternPreview(pattern: typed, jobs: page?.jobs ?? [], withoutPattern: withoutPattern)
    }
}

/// Which of the last jobs a pattern finds.
struct PatternPreview: View {
    private enum Finding: Equatable {
        case flaw(JobPattern.Flaw)
        case matches([Job])
    }

    private struct Look: Equatable {
        var pattern: String
        var jobs: [Job.ID]
    }

    var pattern: String
    var jobs: [Job]
    var withoutPattern: String
    @State private var finding: Finding?

    var body: some View {
        let pattern = pattern.trimmingCharacters(in: .whitespaces)
        Group {
            if pattern.isEmpty {
                Text(withoutPattern).foregroundStyle(.secondary)
            } else if case .flaw(let flaw) = finding {
                DoubtRow(flaw.sentence)
            } else if case .matches(let matches) = finding, !jobs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(words(matches.count))
                    ForEach(names(of: matches).prefix(3), id: \.self) { name in
                        Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            } else {
                Text("Shows which jobs match as soon as some ran here.").foregroundStyle(.secondary)
            }
        }
        .task(id: Look(pattern: pattern, jobs: jobs.map(\.id))) {
            let found = await Self.look(for: pattern, in: jobs)
            if !Task.isCancelled { finding = found }
        }
    }

    /// Away from the main thread, because a pattern can be slow.
    @concurrent private static func look(for pattern: String, in jobs: [Job]) async -> Finding {
        do throws(JobPattern.Flaw) {
            let answers = try await JobPattern.checked(pattern).answers(for: jobs.map(\.names))
            return .matches(zip(jobs, answers).filter { $1 == .match }.map(\.0))
        } catch {
            return .flaw(error)
        }
    }

    private func words(_ matches: Int) -> String {
        if jobs.count == 1 { return "The last job \(matches == 1 ? "matches" : "does not match")." }
        return "\(matches == 0 ? "None" : "\(matches)") of the last \(jobs.count) jobs match."
    }

    /// Each kind of job once, the last one first.
    private func names(of jobs: [Job]) -> [String] {
        var seen: Set<String> = []
        return jobs.map { [$0.repo.repoName, $0.workflow, $0.name ?? "", $0.branch].filter { !$0.isEmpty }.joined(separator: " · ") }
            .filter { seen.insert($0).inserted }
    }
}

/// Why a job can wait that does not match, and what helps.
struct LabelHint: View {
    let link: MachineLink

    var body: some View {
        Text("GitHub hands out jobs by label, so a job that is held back also holds back later jobs with the same label. "
            + "To avoid that, give it an image of its own, for example with “runs-on: \(link.label(for: "heavy").inOneLine)”.")
            .font(.subheadline).foregroundStyle(.secondary)
    }
}

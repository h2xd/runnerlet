import RunnerKit
import RunnerWire
import SwiftUI

/// The list of jobs, or one job on top of it. The list stays, so that the way
/// back leads to the same filter and the same line.
struct JobsPlace: View {
    let link: MachineLink
    let model: AppModel
    @State private var hasList = false

    var body: some View {
        let job = model.place.job
        ZStack {
            if job == nil || hasList {
                JobsPageView(link: link, model: model, isOnTop: job == nil)
                    .opacity(job == nil ? 1 : 0).allowsHitTesting(job == nil).accessibilityHidden(job != nil)
                    .onAppear { hasList = true }
            }
            if let job { JobPage(link: link, id: job, model: model).id(job) }
        }
    }
}

/// Every job, newest first.
struct JobsPageView: View {
    let link: MachineLink
    let model: AppModel
    /// False while one job covers the list.
    var isOnTop = true
    /// Nil shows them all.
    @State var result: JobResult?
    @State private var older: [Job] = []
    @State private var hasMore = false

    private var repo: RepoStatus.ID? { model.place.repo }
    private var repos: [RepoStatus] { link.snapshot?.repos ?? [] }

    @ViewBuilder private var nothing: some View {
        if result == nil, repo == nil {
            EmptyPage(title: "No jobs yet", detail: "Every job that runs here gets a line in this list.") {
                IconTile(icon: .job, size: 56)
            } actions: {
                Button("See What Comes Next") { model.go(Place(.overview)) }
            }
        } else if result == .running, link.snapshot?.running.isEmpty == true {
            EmptyPage(title: "Coffee break", detail: "No job is running. The next one starts on its own.") { Coffee(size: 13) } actions: { showAll }
        } else {
            EmptyPage(title: "No job matches", detail: filterWords) { IconTile(icon: .job, size: 56) } actions: { showAll }
        }
    }

    private var showAll: some View {
        Button("Show All Jobs") {
            result = nil
            model.go(Place(.jobs))
        }
    }

    /// "No job of octocat/hello failed."
    private var filterWords: String {
        let whose = repos.first { $0.id == repo }.map { "No job of \($0.name)" } ?? "No job"
        return switch result {
        case nil: "\(whose) ran here."
        case .running: "\(whose) is running."
        case .success: "\(whose) passed."
        case .failure: "\(whose) failed."
        case .stopped: "\(whose) was stopped."
        case .skipped, .unknown: "\(whose) ended without a result."
        }
    }

    private var query: JobQuery { JobQuery(repoId: repo, result: result) }

    var body: some View {
        CardPage {
            Picker("Result", selection: $result) {
                Text("All").tag(JobResult?.none)
                ForEach([.running, .success, .failure, .stopped] as [JobResult], id: \.self) { Text($0.word).tag(Optional($0)) }
            }
            .pickerStyle(.segmented).labelsHidden()
            FromRunner(link: link, call: .jobs(query), topics: [.jobs]) { page in
                let jobs = page.jobs + older.filter { job in !page.jobs.contains { $0.id == job.id } }
                VStack(spacing: 12) {
                    if jobs.isEmpty {
                        nothing.frame(minHeight: 340)
                    } else {
                        JobList(jobs: jobs, link: link, model: model, isLong: true)
                    }
                    if older.isEmpty ? page.more : hasMore, let last = jobs.last {
                        ActionButton(title: "Show Older Jobs") {
                            let asked = query
                            var next = asked
                            next.after = last.id
                            do {
                                let page = try await link.ask(.jobs(next))
                                // The user may look at others by now.
                                if query == asked { (older, hasMore) = (jobs + page.jobs, page.more) }
                            } catch RequestError.refused {
                                // The last one is no longer in the list, so it starts over.
                                older = []
                            }
                            return nil
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: query) { older = [] }
        .toolbar { if isOnTop { ToolbarItem { repoPicker } } }
    }

    private var repoPicker: some View {
        Picker("Repository", selection: Binding(get: { repo }, set: { model.go(Place(.jobs, repo: $0)) })) {
            Text("All Repositories").tag(RepoStatus.ID?.none)
            Divider()
            ForEach(repos) { Text($0.name).tag(Optional($0.id)) }
        }
        .pickerStyle(.menu)
    }
}

/// Jobs in a card. A click opens one.
struct JobList: View {
    let jobs: [Job]
    let link: MachineLink
    let model: AppModel
    var isLong = false

    var body: some View {
        Rows(indent: 32, isLong: isLong) { ForEach(jobs) { job in JobRow(job: job, result: link.known(job.result)) { model.go(Place(.jobs, job: job.id, repo: model.place.repo)) } } }
    }
}

private struct JobRow: View {
    let job: Job
    let result: JobResult
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                ResultIcon(result: result).font(.system(size: 17)).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.repo.isEmpty ? "Deleted repository" : job.repo).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text([job.workflow, job.branch].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    if result == .running { JobClock(start: job.startedAt) } else { Text(job.duration.map(Format.duration) ?? "–").monospacedDigit() }
                    Group {
                        if let end = job.finishedAt {
                            TimelineView(.everyMinute) { time in Text(Format.ago(end, now: time.date)) }
                        } else {
                            Text(result == .running ? "since \(Format.time(job.startedAt))" : "last seen running")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                .lineLimit(1).fixedSize()
                Chevron()
            }
            .rowRoom()
        }
        .buttonStyle(RowButton())
    }
}

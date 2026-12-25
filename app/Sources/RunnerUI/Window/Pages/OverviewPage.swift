import RunnerKit
import RunnerWire
import SwiftUI

struct OverviewPage: View {
    let link: MachineLink
    let model: AppModel
    @AppStorage("overviewRange") private var range = SeriesRange.day

    var body: some View {
        CardPage {
            if let now = link.snapshot {
                let toDos = link.toDos(model.settings.value)
                if !toDos.isEmpty {
                    Titled("Needs you", count: toDos.count) { ToDoCard(toDos: toDos, link: link, model: model) }
                }
                if link.isOnline, !now.notices.isEmpty {
                    Card {
                        VStack(spacing: 10) { ForEach(now.notices) { ProblemRow(problem: $0, link: link, model: model) } }
                    }
                }
                if link.isOnline, let pause = now.pause { Card { PauseNotice(pause: pause, link: link, model: model) } }
                if let note = model.note(about: link) { Card { NoteRow(note: note) } }
                if link.isOnline, let rest = Resting(now, link: link, model: model) { Card { rest } }
                if !now.running.isEmpty, link.isOnline {
                    Titled("Running now") {
                        RunningCard(jobs: now.running, link: link, model: model)
                    } trailing: {
                        Text("\(now.running.count) of \(now.slots) slots").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                if now.stats.total > 0 {
                    Titled("Last \(now.stats.days) days") {
                        VStack(spacing: 12) {
                            HStack(spacing: 12) { tiles(now) }.fixedSize(horizontal: false, vertical: true)
                            Card { DayChart(days: now.days) }
                        }
                    }
                }
                if now.repos.count > 1 {
                    Titled("Repositories") {
                        RepoCard(link: link, model: model)
                    } trailing: {
                        Button("Edit Widgets") { model.go(Place(.widgets)) }.buttonStyle(.link).help("Show repositories in the panel and the menu bar")
                    }
                }
                if !now.isNew {
                    Titled("CPU and RAM") {
                        FromRunner(link: link, call: .series(range), topics: [.samples], every: range.samplesPerLoad) { series in
                            UsageCharts(series: series, range: range)
                        }
                    } trailing: {
                        Picker("Range", selection: $range) {
                            ForEach(SeriesRange.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
                if !now.recent.isEmpty {
                    Titled("Last jobs") {
                        JobList(jobs: Array(now.recent.prefix(5)), link: link, model: model)
                    } trailing: {
                        Button("Show All") { model.go(Place(.jobs)) }.buttonStyle(.link)
                    }
                }
                if now.isNew, link.machine.route == .thisMac { GitHubLinks(repo: now.repos.first?.name) }
            }
        }
    }

    @ViewBuilder private func tiles(_ now: Snapshot) -> some View {
        let stats = now.stats
        let stopped = stats.stopped + stats.other
        StatTile(title: "Jobs", value: "\(stats.total)", detail: stopped > 0 ? "\(stopped) stopped" : nil)
        StatTile(title: "Passed", value: stats.successRate.map(Format.percent) ?? "–", detail: "\(stats.failure) failed")
        StatTile(title: "Average time", value: stats.avgSeconds > 0 ? Format.duration(TimeInterval(stats.avgSeconds)) : "–", detail: "per job")
        if let last = now.recent.first {
            TimelineView(.everyMinute) { time in
                StatTile(title: "Last job", value: last.result.word, detail: Format.ago(last.finishedAt ?? last.startedAt, now: time.date))
            }
        }
    }
}

private struct ToDoCard: View {
    let toDos: [ToDo]
    let link: MachineLink
    let model: AppModel

    var body: some View {
        Rows(indent: 44) {
            ForEach(toDos) { toDo in
                ToDoRow(toDo: toDo, link: link, model: model, isFirst: toDo.id == toDos.first?.id).rowRoom(12)
            }
        }
        .animation(.smooth, value: toDos)
    }
}

extension SeriesRange {
    var title: String {
        switch self {
        case .hour: "1 h"
        case .day: "24 h"
        case .week: "7 days"
        case .month: "30 days"
        }
    }

    /// One new sample changes nothing one can see in a long range.
    var samplesPerLoad: Int { self == .hour ? 1 : 15 }
}

/// How each repository runs. A click shows its jobs.
private struct RepoCard: View {
    let link: MachineLink
    let model: AppModel

    var body: some View {
        Rows(indent: 32) { ForEach(link.snapshot?.repos ?? []) { repo in row(repo, link.running(of: repo)) } }
    }

    private func row(_ repo: RepoStatus, _ running: [RunningJob]) -> some View {
        Button { model.go(Place(.jobs, repo: repo.id)) } label: {
            HStack(spacing: 12) {
                RepoIcon(repo: repo, running: running).font(.system(size: 17)).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repo.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    RepoWords(repo: repo, running: running).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                JobStrip(jobs: repo.recent, isRunning: !running.isEmpty, height: 26).frame(width: 110)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(repo.stats.successRate.map(Format.percent) ?? "–").monospacedDigit()
                    Text(Format.jobs(repo.stats.total)).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(width: 60, alignment: .trailing)
                Chevron()
            }
            .rowRoom()
        }
        .buttonStyle(RowButton())
    }
}

private struct RunningCard: View {
    /// More jobs than this stand in two columns.
    private static let mostRows = 6
    private static let mostCells = 12

    let jobs: [RunningJob]
    let link: MachineLink
    let model: AppModel
    @State private var showsAll = false

    var body: some View {
        Group {
            if jobs.count <= Self.mostRows {
                Rows(indent: 32) { ForEach(jobs, content: row) }
            } else {
                let list = RunningList(jobs, most: showsAll ? jobs.count : Self.mostCells)
                VStack(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) { ForEach(list.shown, content: cell) }
                    if !list.rest.isEmpty || showsAll {
                        Button(showsAll ? "Show Fewer" : "Show \(list.rest.count) More") { showsAll.toggle() }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .animation(.smooth, value: jobs.map(\.id))
        .animation(.smooth, value: showsAll)
    }

    private func cell(_ job: RunningJob) -> some View {
        Button { if let id = job.jobId { model.go(Place(.jobs, job: id)) } } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    ResultIcon(result: .running).font(.system(size: 13))
                    Text(job.repo.isEmpty ? "A job" : job.repo.repoName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(job.workflow).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    JobClock(start: job.startedAt, size: 12)
                }
                memory(job)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
        }
        .buttonStyle(RowButton())
        .modifier(Surface())
        .help(job.memUsedBytes > 0 ? "\(Format.bytes(job.memUsedBytes)) of \(Format.bytes(job.memLimitBytes)) of RAM" : "Starting…")
    }

    private func memory(_ job: RunningJob) -> some View {
        Meter(
            usage: Usage(mac: nil, jobs: Double(job.memUsedBytes) / Double(max(job.memLimitBytes, 1))),
            color: job.memWarning ? .attention : .memory)
    }

    private func row(_ job: RunningJob) -> some View {
        Button { if let id = job.jobId { model.go(Place(.jobs, job: id)) } } label: {
            HStack(spacing: 12) {
                ResultIcon(result: .running).font(.system(size: 17)).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.repo.isEmpty ? "A job" : job.repo).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text([job.workflow, job.branch].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.memUsedBytes > 0 ? "\(Format.bytes(job.memUsedBytes)) of \(Format.bytes(job.memLimitBytes))" : "Starting…")
                        .font(.caption).foregroundStyle(job.memWarning ? Color.attention : .secondary)
                    memory(job)
                }
                .frame(width: 120)
                JobClock(start: job.startedAt).frame(minWidth: 52, alignment: .trailing)
                Chevron()
            }
            .rowRoom()
        }
        .buttonStyle(RowButton())
    }
}

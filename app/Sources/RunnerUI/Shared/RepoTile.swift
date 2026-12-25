import RunnerKit
import RunnerWire
import SwiftUI

/// How one repository runs, in the shape that the user chose.
struct RepoTile: View {
    let widget: RepoWidget
    let repo: RepoStatus
    let running: [RunningJob]

    var body: some View {
        Tile {
            switch widget.size {
            case .small:
                VStack(alignment: .leading, spacing: 8) {
                    title
                    if let figure = widget.figure.words(repo.stats) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(figure.value).font(.system(size: 22, weight: .semibold, design: .rounded))
                                .foregroundStyle(figure.value == "–" ? .secondary : .primary).contentTransition(.numericText())
                            Text(figure.meaning).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    chart(height: 22)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .wide:
                HStack(spacing: 10) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    chart(height: 26).frame(width: widget.chart == .off ? nil : 92)
                    if let figure = widget.figure.words(repo.stats) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(figure.value).font(.system(size: 13, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                            Text(figure.meaning).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        .fixedSize()
                    }
                }
            }
        }
        .animation(.smooth, value: repo.stats)
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        HStack(spacing: 9) {
            RepoIcon(repo: repo, running: running).font(.system(size: 16)).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(widget.name(of: repo)).font(.system(size: 12, weight: .semibold)).truncationMode(.middle)
                RepoWords(repo: repo, running: running, ink: .secondaryOnGlass).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
    }

    @ViewBuilder private func chart(height: CGFloat) -> some View {
        switch widget.chart {
        case .jobs: JobStrip(jobs: repo.recent, isRunning: !running.isEmpty, height: height)
        case .days: DayStrip(days: repo.days, height: height, gap: 2)
        case .off: EmptyView()
        }
    }
}

extension RepoWidget.Figure {
    /// The number and what it means.
    func words(_ stats: JobStats) -> (value: String, meaning: String)? {
        switch self {
        case .passed: (stats.successRate.map(Format.percent) ?? "–", "passed")
        case .time: (stats.avgSeconds > 0 ? Format.duration(TimeInterval(stats.avgSeconds)) : "–", "average")
        case .count: ("\(stats.total)", stats.total == 1 ? "job" : "jobs")
        case .off: nil
        }
    }
}

struct RepoIcon: View {
    let repo: RepoStatus
    let running: [RunningJob]

    var body: some View {
        if !running.isEmpty {
            ResultIcon(result: .running)
        } else if !repo.takesJobs {
            quiet("pause.circle.fill")
        } else if let last = repo.recent.first {
            ResultIcon(result: last.result)
        } else {
            quiet("circle.dashed")
        }
    }

    private func quiet(_ symbol: String) -> some View {
        Image(systemName: symbol).symbolRenderingMode(.hierarchical).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

/// What a repository does, in a few words.
struct RepoWords: View {
    let repo: RepoStatus
    let running: [RunningJob]
    /// The clock is drawn without SwiftUI and does not know what it stands on.
    var ink = NSColor.secondaryLabelColor

    var body: some View {
        if let job = running.first {
            if running.count == 1 {
                JobClock(start: job.startedAt, words: "Running ", size: 11, color: ink)
            } else {
                Text("\(running.count) jobs running")
            }
        } else if !repo.takesJobs {
            Text("Takes no jobs")
        } else if let last = repo.recent.first {
            TimelineView(.everyMinute) { time in Text(Format.ago(last.finishedAt ?? last.startedAt, now: time.date)) }
        } else {
            Text("No job yet")
        }
    }
}

extension MachineLink {
    /// None while the Mac is out of reach, because nobody knows then.
    func running(of repo: RepoStatus) -> [RunningJob] { isOnline ? snapshot?.running(of: repo) ?? [] : [] }

    /// A job that was running when the Mac went out of reach may have ended.
    func known(_ result: JobResult) -> JobResult { result == .running && !isOnline ? .unknown : result }
}

/// The last ten jobs, the newest at the end. A bar is as high as its job took
/// long. A failed one has a cross, so that it does not depend on the color.
struct JobStrip: View {
    private static let places = 10

    /// The last finish first.
    var jobs: [Job]
    var isRunning = false
    var height: CGFloat
    @State private var pointed: Job.ID?

    var body: some View {
        let shown = Array(jobs.prefix(Self.places - (isRunning ? 1 : 0)).reversed())
        let longest = max(shown.compactMap(\.duration).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<(Self.places - shown.count - (isRunning ? 1 : 0)), id: \.self) { _ in
                Capsule().fill(.quaternary).frame(height: 3).frame(maxWidth: .infinity)
            }
            ForEach(shown) { job in
                bar(job.result == .success || job.result == .failure ? job.result.color : .secondary.opacity(0.45), height: max(9, height * (job.duration ?? 0) / longest))
                    .overlay(alignment: .bottom) {
                        if job.result == .failure {
                            Image(systemName: "xmark").font(.system(size: 5, weight: .black)).foregroundStyle(Color.sign).padding(.bottom, 2)
                        }
                    }
                    .opacity(pointed == nil || pointed == job.id ? 1 : 0.4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .contentShape(.rect)
                    .onHover { pointed = $0 ? job.id : (pointed == job.id ? nil : pointed) }
                    .help(words(job))
            }
            if isRunning { bar(.running, height: height).opacity(0.5).help("Running now") }
        }
        .frame(height: height, alignment: .bottom)
        .animation(.snappy(duration: 0.15), value: pointed)
        .animation(.smooth, value: shown.map(\.id))
        .accessibilityElement()
        .accessibilityLabel(summary(shown))
    }

    private func bar(_ color: Color, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(maxWidth: .infinity).frame(height: height)
    }

    private func words(_ job: Job) -> String {
        [job.duration.map { "\(job.result.word) in \(Format.duration($0))" } ?? job.result.word, job.workflow, job.branch]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func summary(_ jobs: [Job]) -> String {
        guard let last = jobs.last else { return "" }
        if jobs.count == 1 { return "Last job \(last.result.word.lowercased())" }
        let failed = jobs.count { $0.result == .failure }
        return "\(failed) of the last \(jobs.count) jobs failed"
    }
}

/// The widgets of one Mac in rows, as the panel shows them.
struct RepoGrid<Cell: View>: View {
    let widgets: [RepoWidget]
    let link: MachineLink
    @ViewBuilder let cell: (RepoTile) -> Cell

    var body: some View {
        let repos = Dictionary(uniqueKeysWithValues: (link.snapshot?.repos ?? []).map { ($0.id, $0) })
        let rows = widgets.filter { repos[$0.id.repo] != nil }.rows
        if !rows.isEmpty {
            VStack(spacing: PanelView.gap) {
                ForEach(rows, id: \.first?.id) { row in
                    HStack(spacing: PanelView.gap) {
                        ForEach(row) { widget in
                            if let repo = repos[widget.id.repo] { cell(RepoTile(widget: widget, repo: repo, running: link.running(of: repo))) }
                        }
                        if row.count == 1, row[0].size == .small { Color.clear }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

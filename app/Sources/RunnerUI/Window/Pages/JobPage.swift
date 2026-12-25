import Charts
import RunnerKit
import RunnerWire
import SwiftUI

/// One job: how it went, its steps and what it used.
struct JobPage: View {
    let link: MachineLink
    let id: Job.ID
    let model: AppModel
    /// What came of Stop. The button is gone by then.
    @State private var note: Note?
    @Environment(\.openURL) private var openURL

    var body: some View {
        FromRunner(link: link, call: .job(id), topics: [.jobs, .samples], isPage: true, wayOut: WayOut(title: "Show All Jobs") { model.go(Place(.jobs)) }) { detail in
            CardPage {
                header(detail)
                if let note { Card { NoteRow(note: note) } }
                HStack(spacing: 12) { tiles(detail) }.fixedSize(horizontal: false, vertical: true)
                if detail.points.count > 1 { Titled("RAM and CPU of this job") { JobCharts(detail: detail) } }
                Titled("Steps") {
                    let github = detail.githubUrl.map { url in WayOut(title: "Open on GitHub") { openURL(url) } }
                    FromRunner(link: link, call: .steps(job: id), topics: [.jobs], wayOut: github) { StepList(steps: $0.steps, job: detail) }
                }
            }
            .toolbar { ToolbarItemGroup { actions(detail) } }
            .animation(.smooth, value: note)
        }
    }

    private func header(_ detail: JobDetail) -> some View {
        HStack(spacing: 14) {
            ResultIcon(result: link.known(detail.job.result)).font(.system(size: 34))
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.job.repo).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text([detail.job.workflow, detail.job.name ?? "", detail.job.branch].filter { !$0.isEmpty }.joined(separator: " · "))
                    if !detail.job.image.isEmpty {
                        Text("·")
                        Image(systemName: Icon.images.symbol).font(.system(size: 10)).accessibilityLabel("Image")
                        Text(detail.job.image)
                    }
                }
                .foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, Rows<EmptyView>.inset)
    }

    @ViewBuilder private func tiles(_ detail: JobDetail) -> some View {
        let job = detail.job
        if let time = job.duration {
            StatTile(title: "Duration", value: Format.duration(time), detail: job.finishedAt.map { "\(job.result.word) at \(Format.time($0))" })
        } else if !link.isOnline {
            StatTile(title: "Duration", value: "–", detail: "Last seen running")
        } else {
            StatTile(title: "Duration", start: job.startedAt, detail: "Running since \(Format.time(job.startedAt))")
        }
        StatTile(title: "Started", value: Format.ago(job.startedAt), detail: job.startedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Format.locale)))
        StatTile(title: "Most RAM", value: detail.memPeakBytes > 0 ? Format.bytes(detail.memPeakBytes) : "–",
                 detail: detail.memWarning ? "Close to the limit of \(Format.bytes(detail.memLimitBytes))" : detail.memLimitBytes > 0 ? "of \(Format.bytes(detail.memLimitBytes))" : nil,
                 tint: detail.memWarning ? .attention : nil)
        if let cpu = job.usage?.cpuPeakPercent {
            StatTile(title: "Most CPU", value: Format.cores(cpu / 100), detail: job.usage?.cores.map { "of \($0)" })
        }
    }

    @ViewBuilder private func actions(_ detail: JobDetail) -> some View {
        if link.known(detail.job.result) == .running {
            ActionButton(title: "Stop Job", symbol: "stop.fill", role: .destructive, tell: { note = $0 }) {
                Note(try await link.ask(.cancel(job: id)))
            }
            .labelStyle(.titleAndIcon)
        }
        if let url = detail.githubUrl {
            Button("Open on GitHub", systemImage: "arrow.up.right") { openURL(url) }.help("Open this run on GitHub")
        }
    }
}

private struct StepList: View {
    var steps: [JobSteps.Step]
    var job: JobDetail

    var body: some View {
        if steps.isEmpty {
            Card {
                HStack {
                    Text(job.job.result == .running ? "The steps show up when the job has begun." : "GitHub no longer has the steps of this job.").foregroundStyle(.secondary)
                    Spacer()
                    if let url = job.githubUrl { Link("Open on GitHub", destination: url).buttonStyle(.bordered).controlSize(.small) }
                }
            }
        } else {
            let longest = max(steps.compactMap(\.duration).max() ?? 0, 1)
            Rows(indent: 32) {
                ForEach(steps) { step in
                    HStack(spacing: 12) {
                        icon(step).font(.system(size: 15)).frame(width: 20)
                        Text(step.name).lineLimit(1)
                        Spacer(minLength: 16)
                        // All begin at the same place, so that one can compare them.
                        Capsule().fill(step.result == .failure ? Color.failed : .secondary.opacity(0.4))
                            .frame(width: max(4, 100 * (step.duration ?? 0) / longest), height: 4)
                            .frame(width: 100, alignment: .leading)
                            .opacity(step.duration == nil ? 0 : 1)
                        Text(step.duration.map(Format.duration) ?? "").foregroundStyle(.secondary).monospacedDigit()
                            .frame(width: 60, alignment: .trailing)
                    }
                    .rowRoom()
                }
            }
        }
    }

    @ViewBuilder private func icon(_ step: JobSteps.Step) -> some View {
        if let result = step.result {
            ResultIcon(result: result)
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary).accessibilityLabel("Waiting")
        }
    }
}

private struct JobCharts: View {
    var detail: JobDetail
    @State private var pointed: Date?

    private var times: [Date] {
        guard let first = detail.points.first, let last = detail.points.last else { return [] }
        return TimeAxis.marks(from: first.at, to: last.at, atMost: 4)
    }

    private var isShort: Bool {
        guard let first = detail.points.first, let last = detail.points.last else { return true }
        return last.at.timeIntervalSince(first.at) < 240
    }

    var body: some View {
        let point = pointed.flatMap { date in
            detail.points.min { abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date)) }
        }
        HStack(spacing: 12) {
            chart("RAM", .memory, value: { Double($0.memUsedBytes) }, limit: Double(detail.memLimitBytes), point) { Format.bytes(Int64($0)) }
            chart("CPU", .cpu, value: { $0.cpuPercent.map { $0 / 100 } }, limit: nil, point, words: Format.cores)
        }
    }

    private func chart(
        _ title: String, _ color: Color, value: @escaping (JobDetail.Point) -> Double?, limit: Double?,
        _ point: JobDetail.Point?, words: @escaping (Double) -> String
    ) -> some View {
        // The last number of a job that is over says little.
        let shown = point.map(value) ?? (detail.job.finishedAt == nil ? detail.points.compactMap(value).last : nil)
        // Whole cores, so that the axis has round numbers.
        let top = limit ?? max(1, (detail.points.compactMap(value).max() ?? 0).rounded(.up))
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).fontWeight(.semibold)
                    Spacer()
                    Text(shown.map(words) ?? "").foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.subheadline)
                Chart {
                    ForEach(detail.points) { sample in
                        if let y = value(sample) {
                            AreaMark(x: .value("Time", sample.at), y: .value(title, y)).foregroundStyle(color.opacity(0.12)).interpolationMethod(.monotone)
                            LineMark(x: .value("Time", sample.at), y: .value(title, y)).foregroundStyle(color).interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                        }
                    }
                    if let limit, limit > 0 {
                        RuleMark(y: .value("Limit", limit)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            .annotation(position: .bottom, alignment: .leading) { Text("Limit").font(.caption2).foregroundStyle(.secondary) }
                    }
                    if let point { RuleMark(x: .value("Time", point.at)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1)) }
                }
                .chartYScale(domain: 0...(max(top, limit ?? 0) * 1.04))
                .chartYAxis {
                    AxisMarks(values: limit.map { [0, $0 / 2, $0] } ?? [0, top / 2, top]) { mark in
                        AxisGridLine()
                        AxisValueLabel { if let y = mark.as(Double.self) { Text(y == 0 ? "0" : words(y)) } }
                    }
                }
                .chartXAxis { timeLabels(times, isShort ? .dateTime.hour().minute().second().locale(Format.locale) : .dateTime.hour().minute().locale(Format.locale)) }
                .chartXSelection(value: $pointed)
                .frame(height: 110)
            }
        }
    }
}

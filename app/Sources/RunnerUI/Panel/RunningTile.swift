import RunnerKit
import RunnerWire
import SwiftUI

struct RunningTile: View {
    private static let shown = 4

    let jobs: [RunningJob]
    let link: MachineLink
    let model: AppModel

    var body: some View {
        let list = RunningList(jobs, most: Self.shown)
        Tile(padding: 4) {
            VStack(spacing: 0) {
                ForEach(list.shown) { job in
                    RunningRow(job: job, link: link, model: model) { model.open(Place(.jobs, job: job.jobId), on: link) }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if !list.rest.isEmpty {
                    MoreJobsRow(list: list) { model.open(Place(.overview), on: link) }
                }
            }
        }
        .animation(.smooth, value: jobs.map(\.id))
    }
}

/// Counts the running jobs that the tile has no room for.
struct MoreJobsRow: View {
    let list: RunningList
    let open: () -> Void
    @State private var isPointed = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 9) {
                Image(systemName: "ellipsis.circle.fill").symbolRenderingMode(.hierarchical).foregroundStyle(Color.running)
                    .font(.system(size: 18)).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(list.rest.count) more jobs").font(.system(size: 13, weight: .semibold)).contentTransition(.numericText())
                    Text(list.restByRepo).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                Chevron()
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(.primary.opacity(isPointed ? 0.07 : 0), in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isPointed = $0 }
        .animation(.snappy(duration: 0.15), value: isPointed)
        .help("Show all running jobs")
    }
}

struct RunningRow: View {
    let job: RunningJob
    let link: MachineLink
    let model: AppModel
    let open: () -> Void
    @State private var isPointed = false
    @State private var asks = false
    @State private var stopping = false

    var body: some View {
        HStack(spacing: 9) {
            Button(action: open) {
                HStack(spacing: 9) {
                    ResultIcon(result: .running).font(.system(size: 18)).frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(job.repo.isEmpty ? "A job" : job.repo.repoName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if stopping {
                        Text("Stopping…").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else if !asks {
                        numbers
                    }
                }
                .padding(.vertical, 6).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityActions { if job.jobId != nil, !stopping { Button("Stop Job", action: stop) } }
            if !stopping { stopButton }
        }
        .padding(.horizontal, 8)
        .background(.primary.opacity(isPointed ? 0.07 : 0), in: .rect(cornerRadius: 16, style: .continuous))
        .onHover { inside in
            withAnimation(.snappy(duration: 0.15)) {
                isPointed = inside
                if !inside { asks = false }
            }
        }
    }

    private var subtitle: String {
        [job.workflow, job.branch].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var numbers: some View {
        VStack(alignment: .trailing, spacing: 1) {
            JobClock(start: job.startedAt, size: 12, weight: .medium, color: .primaryOnGlass)
            Text(job.memUsedBytes > 0 ? Format.bytes(job.memUsedBytes) : " ").font(.system(size: 11))
                .foregroundStyle(job.memWarning ? Color.attention : .secondary)
                .help(job.memWarning ? "This job is close to its RAM limit of \(Format.bytes(job.memLimitBytes))." : "")
        }
    }

    @ViewBuilder private var stopButton: some View {
        if asks {
            Button(role: .destructive, action: stop) { Text("Stop Job").foregroundStyle(Color.sign) }
                .buttonStyle(.borderedProminent).tint(.failed).controlSize(.small)
                .transition(.scale(0.8, anchor: .trailing).combined(with: .opacity))
        } else if isPointed, job.jobId != nil {
            Button("Stop this job", systemImage: "stop.fill") { withAnimation(.snappy) { asks = true } }
                .labelStyle(.iconOnly).font(.system(size: 9)).buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.small)
                .transition(.scale(0.6).combined(with: .opacity))
        }
    }

    private func stop() {
        guard let id = job.jobId else { return }
        stopping = true
        Task {
            switch await link.result(of: .cancel(job: id)) {
            // The row goes away, so the note stands somewhere else.
            case .success(let done): if done.remedy != nil { model.say(Note(done), about: link) }
            case .failure(let error):
                (stopping, asks) = (false, false)
                model.say(Note(error), about: link)
            }
        }
    }
}

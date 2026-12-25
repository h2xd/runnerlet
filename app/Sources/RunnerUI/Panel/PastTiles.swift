import RunnerKit
import RunnerWire
import SwiftUI

/// The last jobs, each on its own tile, and a hint when other limits fit them
/// better.
struct RecentTiles: View {
    let now: Snapshot
    let link: MachineLink
    let model: AppModel

    var body: some View {
        ForEach(now.recent.prefix(model.settings.value.panel.recentCount)) { job in
            TileButton("Show this job") { model.open(Place(.jobs, job: job.id), on: link) } label: { Tile { RecentCard(job: job) } }
        }
        if let hint = now.limitsHint, let title = hint.title, link.machine.route == .thisMac, model.settings.value.hiddenHint != hint.topic {
            HintTile(title: title, detail: hint.detail) {
                model.open(Place(.limits), on: link)
            } hide: {
                withAnimation(.smooth) { model.settings.value.hiddenHint = hint.topic }
            }
            .transition(.opacity)
        }
    }
}

/// How a job went and what it used.
struct RecentCard: View {
    let job: Job

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                ResultIcon(result: job.result).font(.system(size: 20)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.repo.repoName).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                    Text([job.workflow, job.branch].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(job.duration.map(Format.duration) ?? "–").font(.system(size: 12, weight: .medium)).monospacedDigit()
                    TimelineView(.everyMinute) { time in
                        Text(Format.ago(job.finishedAt ?? job.startedAt, now: time.date)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
            }
            .lineLimit(1)
            if let usage = job.usage {
                HStack(spacing: 14) {
                    level(.memory, Double(usage.memPeakBytes), of: Double(usage.memLimitBytes)) { Format.bytes(Int64($0)) }
                    level(.cpu, usage.cpuPeakPercent.map { $0 / 100 }, of: usage.cores.map(Double.init), words: Format.cores)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func level(_ gauge: MenuBarLayout.Gauge, _ peak: Double?, of limit: Double?, words: (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text(gauge.title).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(peak.map(words) ?? "–")
            }
            .font(.system(size: 11)).lineLimit(1)
            Meter(usage: Usage(mac: nil, jobs: limit.map { (peak ?? 0) / max($0, 1) } ?? 0), color: gauge.color)
        }
        .frame(maxWidth: .infinity)
        .help(peak.map { "At most \(words($0))\(limit.map { " of \(words($0))" } ?? "")" } ?? "")
    }
}

struct HistoryTile: View {
    var now: Snapshot

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(now.stats.successRate.map { "\(Format.percent($0)) passed" } ?? "No result yet")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text("\(Format.jobs(now.stats.total)) · \(now.stats.days) days").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                DayStrip(days: now.days, height: 30)
            }
        }
    }
}

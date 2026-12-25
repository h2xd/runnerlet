import RunnerKit
import RunnerWire
import SwiftUI

struct UsageTiles: View {
    var now: Snapshot

    var body: some View {
        HStack(spacing: PanelView.gap) {
            UsageTile(gauge: .cpu, usage: now.cpu, detail: Format.cores(Double(now.machine.cores)),
                      whole: now.sparkline(\.cpuPercent), jobs: now.sparkline(\.jobsCpuPercent))
            UsageTile(gauge: .memory, usage: now.memory, detail: Format.bytes(now.machine.memoryBytes),
                      whole: now.sparkline(\.memUsedPercent), jobs: [])
        }
    }
}

struct UsageTile: View {
    var gauge: MenuBarLayout.Gauge
    var usage: Usage
    var detail: String
    var whole: [Sparkline.Point]
    var jobs: [Sparkline.Point]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: gauge.symbol).foregroundStyle(gauge.color)
                Text(gauge.title)
                Spacer()
                Text(detail).fontWeight(.regular)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(usage.mac.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    // Rolling digits take five times the work of a fade, every ten seconds.
                    .contentTransition(.opacity).animation(.easeInOut(duration: 0.25), value: usage.mac)
                if usage.mac != nil { Text("%").font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.secondary) }
            }
            .padding(.top, 4)
            HStack(spacing: 4) {
                Circle().fill(gauge.color).frame(width: 5, height: 5)
                Text("Jobs \(usage.jobs.map(Format.percent) ?? "–")")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding([.horizontal, .top], 12)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            ZStack {
                Sparkline(points: whole, color: gauge.color, isBackdrop: !jobs.isEmpty)
                Sparkline(points: jobs, color: gauge.color)
            }
            .frame(height: 34)
        }
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .glassEffect(.regular, in: .rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

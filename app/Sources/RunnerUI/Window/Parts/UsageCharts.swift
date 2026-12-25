import Charts
import RunnerKit
import RunnerWire
import SwiftUI

/// CPU and RAM of the Mac over time. Pointing at one chart shows the same
/// moment in both.
struct UsageCharts: View {
    var series: Series
    var range: SeriesRange
    @State private var pointed: Date?

    var body: some View {
        VStack(spacing: 12) {
            if series.host.count < 3 {
                Card { Text("The first readings show up in a few minutes.").foregroundStyle(.secondary) }
            } else {
                charts
            }
        }
    }

    private var charts: some View {
        Group {
            chart(.cpu, whole: \.cpuPercent, jobs: \.jobsCpuPercent)
            chart(.memory, whole: { $0.memUsedPercent }, jobs: nil)
        }
    }

    private func chart(_ gauge: MenuBarLayout.Gauge, whole: @escaping (Series.Point) -> Double?, jobs: ((Series.Point) -> Double?)?) -> some View {
        let point = pointed.flatMap(nearest) ?? series.host.last
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Text(gauge.title).fontWeight(.semibold)
                    if let point {
                        key("Whole Mac", whole(point), gauge.color.opacity(jobs == nil ? 1 : 0.45))
                        if let jobs { key("Jobs", jobs(point), gauge.color) }
                    }
                    Spacer()
                    Text(point.map { pointed == nil ? "Now" : moment($0.at) } ?? "").foregroundStyle(.secondary)
                }
                .font(.subheadline).monospacedDigit()
                Chart {
                    ForEach(runs(whole)) { run in
                        lines(run, "Whole Mac", gauge.color.opacity(jobs == nil ? 1 : 0.45), area: jobs == nil ? 0.12 : 0.08)
                    }
                    if let jobs {
                        ForEach(runs(jobs)) { run in lines(run, "Jobs", gauge.color, area: 0.14) }
                    }
                    if pointed != nil, let point {
                        RuleMark(x: .value("Time", point.at)).foregroundStyle(.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartXScale(domain: series.from...series.to)
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel { if let n = value.as(Int.self) { Text("\(n)%") } }
                    }
                }
                .chartXAxis { timeLabels(TimeAxis.marks(from: series.from, to: series.to, atMost: 8), range.axisFormat) }
                .chartLegend(.hidden)
                .chartXSelection(value: $pointed)
                .frame(height: 120)
            }
        }
        .accessibilityLabel("\(gauge.title) over time")
    }

    private func key(_ name: String, _ percent: Double?, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 10, height: 3)
            Text("\(name) \(percent.map { Format.percent($0 / 100) } ?? "–")").foregroundStyle(.secondary)
        }
    }

    @ChartContentBuilder private func lines(_ run: Run, _ name: String, _ color: Color, area: Double) -> some ChartContent {
        ForEach(run.points, id: \.at) { point in
            AreaMark(x: .value("Time", point.at), yStart: .value("", 0), yEnd: .value(name, point.value), series: .value("Run", "\(name) area \(run.id)"))
                .foregroundStyle(color.opacity(area)).interpolationMethod(.monotone)
            LineMark(x: .value("Time", point.at), y: .value(name, point.value), series: .value("Run", "\(name) \(run.id)"))
                .foregroundStyle(color).interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
        }
    }

    // MARK: Data

    /// Readings without a break. The runner was off between two runs.
    private struct Run: Identifiable {
        var id: Int
        var points: [(at: Date, value: Double)]
    }

    private func runs(_ value: (Series.Point) -> Double?) -> [Run] {
        var runs: [Run] = []
        for point in series.host {
            guard let value = value(point) else { continue }
            if let last = runs.last?.points.last?.at, point.at.timeIntervalSince(last) <= series.gapSeconds {
                runs[runs.count - 1].points.append((point.at, value))
            } else {
                runs.append(Run(id: runs.count, points: [(point.at, value)]))
            }
        }
        return runs
    }

    private func nearest(_ date: Date) -> Series.Point? {
        series.host.min { abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date)) }
    }

    private func moment(_ date: Date) -> String {
        range == .hour || range == .day
            ? date.formatted(.dateTime.hour().minute().locale(Format.locale))
            : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(Format.locale))
    }
}

/// The times below a chart. The last one may reach below the numbers beside
/// the chart, a cut off time says nothing.
func timeLabels(_ times: [Date], _ format: Date.FormatStyle) -> some AxisContent {
    AxisMarks(values: times) { mark in
        AxisValueLabel { if let time = mark.as(Date.self) { Text(time, format: format).fixedSize() } }
    }
}

private extension SeriesRange {
    var axisFormat: Date.FormatStyle {
        switch self {
        case .hour, .day: .dateTime.hour().minute().locale(Format.locale)
        case .week: .dateTime.weekday(.abbreviated).locale(Format.locale)
        case .month: .dateTime.day().month(.abbreviated).locale(Format.locale)
        }
    }
}

import RunnerKit
import RunnerWire
import SwiftUI

/// How much of the Mac the jobs may use, and which jobs may.
struct LimitsPage: View {
    let link: MachineLink
    /// Nil until the user chooses. Until then, exact fields show up when the
    /// steppers cannot show the limits as they are.
    @State private var isAdvanced: Bool?
    /// Also set while a pattern is still missing.
    @State private var takes: RunSettings.Takes?

    var body: some View {
        RunnerForm(link: link, settings: .runSettings, save: { .save($0) }) { $run in
            let isAdvanced = isAdvanced ?? (run.memoryMB < 1024 || run.memoryMB % 512 != 0 || !run.jobPattern.isEmpty)
            let takes = takes ?? run.takes
            Section {
                SettingRow("Jobs at the same time", isAdvanced ? fitting(run) : "Each job gets its own VM. More jobs wait in line.") {
                    if isAdvanced {
                        NumberField(title: "Jobs at the same time", value: $run.maxVms, unit: run.maxVms == 1 ? "job" : "jobs")
                    } else {
                        NumberStepper(title: "Jobs at the same time", value: $run.maxVms, range: RunSettings.jobsAtOnce) { "\($0)" }
                    }
                }
                SettingRow("RAM for each job", memoryWords(run, isAdvanced)) {
                    if isAdvanced {
                        NumberField(title: "RAM for each job", value: $run.memoryMB, unit: "MB")
                    } else {
                        NumberStepper(title: "RAM for each job", value: $run.memoryMB, range: 1024...max(1024, ramOfMac, run.memoryMB), step: 512) { LimitsHint.megabytes($0) }
                    }
                }
                SettingRow("CPU cores for each job", coresWords(run, isAdvanced)) {
                    if isAdvanced {
                        NumberField(title: "CPU cores for each job", value: $run.cpus, unit: run.cpus == 1 ? "core" : "cores")
                    } else {
                        NumberStepper(title: "CPU cores for each job", value: $run.cpus, range: 1...max(cores, run.cpus)) { Format.cores(Double($0)) }
                    }
                }
                if let machine = link.snapshot?.machine { Budget(run: run, machine: machine) }
                Toggle(isOn: Binding(get: { isAdvanced }, set: { self.isAdvanced = $0 })) {
                    Text("Advanced")
                    Text("Type exact numbers, and choose which jobs this Mac takes.")
                }
                if isAdvanced {
                    SettingRow("Look for new jobs", "How often it asks GitHub, every 5 to 3600 seconds.") {
                        NumberField(title: "Look for new jobs", value: $run.pollSeconds, unit: "seconds")
                    }
                }
            }
            .animation(.snappy, value: isAdvanced)
            // Turned off, Advanced does not hide a pattern that is at work.
            if isAdvanced || takes != .all {
                Section {
                    Picker(selection: Binding(get: { takes }, set: { (self.takes, run.takes) = ($0, $0) })) {
                        ForEach(RunSettings.Takes.allCases, id: \.self) { Text($0.words) }
                    } label: {
                        Text("Jobs that this Mac takes")
                        Text(takes == .all ? "Of the repositories that are on." : "The others stay on GitHub for another runner, for up to 24 hours.")
                    }
                    if takes != .all {
                        PatternRows(link: link, pattern: $run.jobPattern, withoutPattern: "Without a pattern, this Mac takes all jobs.")
                        LabelHint(link: link)
                    }
                }
                .animation(.snappy, value: takes)
            }
            if let hint = link.snapshot?.limitsHint { UsageSection(link: link, hint: hint, run: $run) }
        }
    }

    private var ramOfMac: Int { Int((link.snapshot?.machine.memoryBytes ?? 16 << 30) >> 20) }
    private var cores: Int { link.snapshot?.machine.cores ?? 8 }

    private func fitting(_ run: RunSettings) -> String {
        let fits = max(0, (ramOfMac - Budget.memoryOfMac) / max(run.memoryMB, 1))
        return "Up to \(RunSettings.jobsAtOnce.upperBound). With \(run.memoryMB) MB for each, \(fits) fit next to macOS."
    }

    private func memoryWords(_ run: RunSettings, _ isAdvanced: Bool) -> String {
        if run.memoryMB < 1024 { return "Many jobs freeze with less than 1024 MB. Try it with a small one first." }
        return isAdvanced ? "At least \(RunSettings.leastMemoryMB) MB. 1024 MB are 1 GB." : "A job that needs more is ended by its VM."
    }

    private func coresWords(_ run: RunSettings, _ isAdvanced: Bool) -> String {
        if run.maxVms * run.cpus > cores {
            let all = Format.cores(Double(run.maxVms * run.cpus))
            return run.maxVms == 1 ? "This Mac has only \(cores)." : "\(run.maxVms) jobs may use \(all). They share the \(cores) of this Mac."
        }
        return isAdvanced ? "Whole cores, from 1 to \(cores). Apple’s container has no halves." : "The most that one job may use."
    }
}

extension RunSettings {
    fileprivate enum Takes: CaseIterable {
        case all, matches, others

        var words: String {
            switch self {
            case .all: "All Jobs"
            case .matches: "Only Those That Match"
            case .others: "All but Those That Match"
            }
        }
    }

    fileprivate var takes: Takes {
        get { jobPattern.isEmpty ? .all : leavesMatches ? .others : .matches }
        set {
            leavesMatches = newValue == .others
            if newValue == .all { jobPattern = "" }
        }
    }
}

struct NumberStepper: View {
    var title: String
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step = 1
    var words: (Int) -> String

    var body: some View {
        HStack(spacing: 8) {
            Text(words(value)).foregroundStyle(.primary).monospacedDigit().contentTransition(.numericText(value: Double(value)))
            Stepper(title, value: $value, in: range, step: step).labelsHidden()
        }
        .animation(.snappy, value: value)
    }
}

/// A field for an exact number. It hands the number over on Return or when
/// the user leaves it.
private struct NumberField: View {
    /// No limit is longer, and nothing overflows.
    private static let mostDigits = 7

    var title: String
    @Binding var value: Int
    var unit: String

    var body: some View {
        HStack(spacing: 8) {
            CommitField(title: title, text: Binding(get: { "\(value)" }, set: { text in
                if let number = Int(text.filter(\.isWholeNumber).prefix(Self.mostDigits)) { value = number }
            }), width: 84, alignment: .trailing)
            .monospacedDigit()
            Text(unit).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
        }
    }
}

/// Shows what all jobs together take from the RAM of the Mac.
private struct Budget: View {
    /// In MB. macOS itself needs about this much to stay quick.
    static let memoryOfMac = 4096
    /// Thinner blocks look like a pattern, so they grow together.
    private static let thinnest = 5.0

    var run: RunSettings
    var machine: MachineInfo

    var body: some View {
        let whole = Double(machine.memoryBytes) / Double(1 << 20)
        let jobs = Double(run.maxVms * run.memoryMB)
        let left = whole - jobs
        let isTight = left < Double(Self.memoryOfMac)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(run.maxVms == 1 ? "RAM while a job runs" : "RAM while \(run.maxVms) jobs run")
                Spacer()
                Text("\(Format.bytes(Int64(jobs) << 20)) of \(Format.bytes(machine.memoryBytes))").monospacedDigit()
            }
            GeometryReader { bar in
                let gap = 2.0
                let width = (bar.size.width - gap * Double(run.maxVms)) / max(whole, jobs, 1)
                let isFine = Double(run.memoryMB) * width < Self.thinnest
                HStack(spacing: gap) {
                    ForEach(0..<(isFine ? 1 : run.maxVms), id: \.self) { _ in
                        block.fill(isTight ? Color.attention : .memory).frame(width: max(0, (isFine ? jobs : Double(run.memoryMB)) * width))
                    }
                    block.fill(.quaternary)
                }
            }
            .frame(height: 8)
            .animation(.smooth, value: run)
            Label {
                Text(left >= 0
                    ? "\(Format.bytes(Int64(left) << 20)) stay for macOS and your apps\(isTight ? ", which is little." : ".")"
                    : "That is more than this Mac has. Jobs would end early.")
            } icon: {
                if isTight { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.attention) }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var block: RoundedRectangle { RoundedRectangle(cornerRadius: 2.5, style: .continuous) }
}

// MARK: What jobs used

/// What the last jobs used next to the limits, and better limits when there
/// are some.
private struct UsageSection: View {
    let link: MachineLink
    let hint: LimitsHint
    @Binding var run: RunSettings
    @State private var page: JobsPage?

    var body: some View {
        Section {
            peaks.loads($page, from: link, .jobs(JobQuery(measured: true)), topics: [.jobs])
            if let title = hint.memoryTitle, let better = hint.memory {
                row(title, hint.memoryDetail, use: LimitsHint.megabytes(better.to)) { run.memoryMB = better.to }
            }
            if let title = hint.coresTitle, let better = hint.cores {
                row(title, hint.coresDetail, use: Format.cores(Double(better.to))) { run.cpus = better.to }
            }
            if !hint.isUseful, hint.jobs > 0 { quiet }
        } header: {
            Text(hint.jobs > 1 ? "What the last \(hint.jobs) jobs used" : "What jobs used")
        }
    }

    @ViewBuilder private var peaks: some View {
        let jobs = Array((page?.jobs ?? []).reversed())
        if hint.jobs == 0 {
            Text("After the first jobs, this shows how much RAM and CPU they used. After \(LimitsHint.wantedJobs) jobs, it also says when other limits fit better.").foregroundStyle(.secondary)
        } else {
            let memory = jobs.map { Double($0.usage?.memPeakBytes ?? 0) }
            let limit = Double(run.memoryMB) * 1_048_576
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 28) {
                    PeakChart(gauge: .memory, jobs: jobs, peaks: memory, limit: limit) { Format.bytes(Int64($0)) }
                    PeakChart(gauge: .cpu, jobs: jobs, peaks: jobs.map { ($0.usage?.cpuPeakPercent ?? 0) / 100 }, limit: Double(run.cpus), words: Format.cores)
                }
                let over = memory.count { $0 > limit }
                if over > 0 { DoubtRow("\(over == 1 ? "1 of these jobs" : "\(over) of these jobs") used more RAM than that. It would end early.") }
            }
            .padding(.vertical, 6)
            .animation(.smooth, value: run)
        }
    }

    private func row(_ title: String, _ detail: String, use better: String, _ take: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: Icon.hint.symbol).foregroundStyle(.secondary).frame(width: 18).accessibilityLabel("Hint")
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Use \(better)", action: take).buttonStyle(.bordered)
        }
    }

    private var quiet: some View {
        Text(hint.jobs < LimitsHint.wantedJobs
            ? "After \(LimitsHint.wantedJobs) jobs, a hint shows up here when other limits fit better. \(hint.jobs) so far."
            : "Your limits fit these jobs.")
            .foregroundStyle(.secondary)
    }
}

/// The peak of each job below the limit, the last job at the end.
private struct PeakChart: View {
    var gauge: MenuBarLayout.Gauge
    var jobs: [Job]
    var peaks: [Double]
    var limit: Double
    var words: (Double) -> String
    @State private var pointed: Int?

    var body: some View {
        let top = max(limit, peaks.max() ?? 0, 1) * 1.02
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(gauge.title).fontWeight(.semibold)
                Spacer()
                Text(reading).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
            }
            .font(.subheadline)
            GeometryReader { box in
                let step = box.size.width / Double(LimitsHint.wantedJobs)
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(peaks.enumerated()), id: \.offset) { place, peak in
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(gauge == .memory && peak > limit ? Color.attention : gauge.color)
                                .opacity(pointed == nil || pointed == place ? 1 : 0.4)
                                .frame(width: max(1, step - 2), height: max(2, box.size.height * peak / top))
                                .frame(width: step)
                        }
                    }
                    line.offset(y: -box.size.height * limit / top)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .contentShape(.rect)
                .onContinuousHover { phase in
                    if case .active(let place) = phase, step > 0 {
                        let index = Int(place.x / step)
                        pointed = peaks.indices.contains(index) ? index : nil
                    } else {
                        pointed = nil
                    }
                }
            }
            .frame(height: 74)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel("\(gauge.title): \(reading), the limit is \(words(limit))")
    }

    private var line: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Limit \(words(limit))").font(.caption).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText(value: limit))
            Line().stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).frame(height: 1.5)
        }
    }

    private var reading: String {
        if let pointed, jobs.indices.contains(pointed) { return "\(jobs[pointed].repo.repoName) \(words(peaks[pointed]))" }
        return peaks.max().map { "peak \(words($0))" } ?? ""
    }
}

private struct Line: Shape {
    func path(in box: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: box.minX, y: box.midY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.midY))
        }
    }
}

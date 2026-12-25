import RunnerKit
import RunnerWire
import SwiftUI

/// When new jobs wait: now, at the same hours every week, and which ones.
struct PausePage: View {
    let link: MachineLink
    let model: AppModel
    /// Nil until the user chooses. Until then, the pattern shows up when there
    /// is one.
    @State private var isAdvanced: Bool?
    /// Comes back when the user turns Advanced on again.
    @State private var oldPattern = ""

    var body: some View {
        RunnerForm(link: link, settings: .pauseRule, save: { .save($0) }) { $rule in
            let isAdvanced = isAdvanced ?? !rule.pattern.isEmpty
            Section {
                NowRow(link: link, model: model)
                OtherTimeRow(link: link, model: model)
                    // Starts again from the end of another pause.
                    .id(link.snapshot?.pause.map { $0.until ?? .distantFuture })
                if let note = model.note(about: link) { NoteRow(note: note) }
            } footer: {
                Text("Running jobs always finish. GitHub gives up on a job that waits for more than 24 hours.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: $rule.usesHours) {
                    Text("Pause at the same hours every week")
                    Text(rule.usesHours ? rule.hoursWords : "For example while you work on this Mac, or at night.")
                }
                if rule.usesHours { HoursRows(hours: $rule.hours) }
            }
            .animation(.snappy, value: rule.usesHours)
            Section {
                Toggle(isOn: Binding(get: { isAdvanced }, set: { isOn in
                    self.isAdvanced = isOn
                    if !isOn { oldPattern = rule.pattern }
                    rule.pattern = isOn ? oldPattern : ""
                })) {
                    Text("Advanced")
                    Text("Hold only the jobs that match a pattern. All others start.")
                }
                if isAdvanced {
                    PatternRows(link: link, pattern: $rule.pattern, withoutPattern: "Without a pattern, a pause holds all jobs.")
                    LabelHint(link: link)
                }
            }
            .animation(.snappy, value: isAdvanced)
        }
    }
}

extension PauseRule {
    fileprivate var hoursWords: String {
        if hours.days.isEmpty { return "Choose at least one day." }
        return "\(pattern.isEmpty ? "New jobs wait" : "Jobs that match wait") \(hours.words)."
    }
}

// MARK: Now

private struct NowRow: View {
    let link: MachineLink
    let model: AppModel

    var body: some View {
        let pause = link.snapshot?.pause
        SettingRow(pause?.state() ?? "Not paused", pause?.detail(isNextToState: true) ?? words) {
            HStack(spacing: 8) {
                Menu(pause == nil ? "Pause…" : "Change…") { PauseMenu(link: link, model: model) }
                    // With its indicator, a form shows it like a value that is chosen.
                    .menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize()
                if pause != nil { Button("Resume") { model.resume(link) }.buttonStyle(.borderedProminent) }
            }
        }
    }

    private var words: String {
        link.snapshot?.pausePattern.map { "A pause holds only the jobs that match “\($0)”." } ?? "New jobs start on their own. Pause them when you need this Mac for yourself."
    }
}

/// For an end that no menu offers.
private struct OtherTimeRow: View {
    let link: MachineLink
    let model: AppModel
    @State private var end: Date

    init(link: MachineLink, model: AppModel) {
        (self.link, self.model) = (link, model)
        _end = State(initialValue: link.snapshot?.pause?.until ?? .now + 2 * 3600)
    }

    var body: some View {
        let pause = link.snapshot?.pause
        let title = pause == nil ? "Pause until" : "End the pause at"
        // A pause of all jobs stays one, also when there is a pattern.
        let everything = pause != nil && pause?.only == nil && link.snapshot?.pausePattern != nil
        SettingRow(title) {
            HStack(spacing: 8) {
                DatePicker(title, selection: $end, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden().datePickerStyle(.compact)
                Button(pause == nil ? "Pause" : "Change") { model.pause(link, until: end, everything: everything) }.disabled(end <= .now || end == pause?.until)
            }
        }
    }
}

// MARK: Every week

private struct HoursRows: View {
    @Binding var hours: PauseHours

    var body: some View {
        SettingRow("Days") {
            HStack(spacing: 6) { ForEach(Weekday.inOrder(), id: \.self) { DayButton(day: $0, days: $hours.days) } }
        }
        SettingRow("Hours", hours.start == hours.end ? "The same time twice is the whole day." : nil) {
            HStack(spacing: 8) {
                TimePicker(title: "From", minutes: $hours.start)
                Text("to").foregroundStyle(.secondary)
                TimePicker(title: "To", minutes: $hours.end)
            }
        }
    }
}

private struct DayButton: View {
    let day: Weekday
    @Binding var days: Set<Weekday>

    var body: some View {
        let isOn = days.contains(day)
        Button { days.formSymmetricDifference([day]) } label: {
            Text(day.shortName).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(Color.sign) : AnyShapeStyle(.secondary))
                .frame(width: 36, height: 26)
                .background(isOn ? AnyShapeStyle(Color.running) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.15), value: isOn)
        .accessibilityLabel(day.fullName).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct TimePicker: View {
    let title: String
    @Binding var minutes: Int

    var body: some View {
        DatePicker(title, selection: Binding(get: { PauseHours.date(ofMinutes: minutes) }, set: { minutes = PauseHours.minutes(of: $0) }),
                   displayedComponents: .hourAndMinute)
            .labelsHidden().datePickerStyle(.stepperField)
    }
}

import RunnerKit
import SwiftUI

/// How the menu bar item and the panel look, with a live preview.
struct MenuBarPage: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Preview(settings: settings.value, links: model.fleet.links)
                    .listRowInsets(EdgeInsets())
            }
            Section("Menu bar") {
                Picker("Jobs", selection: $settings.value.menuBar.jobs) {
                    Text("Slots").tag(MenuBarStyle.Jobs.slots)
                    Text("Number").tag(MenuBarStyle.Jobs.number)
                    Text("Off").tag(MenuBarStyle.Jobs.off)
                }
                meter("CPU", $settings.value.menuBar.cpu)
                meter("RAM", $settings.value.menuBar.memory)
                Picker(selection: $settings.value.menuBar.scope) {
                    Text("Jobs and Whole Mac").tag(MenuBarStyle.Scope.both)
                    Text("Only Jobs").tag(MenuBarStyle.Scope.jobs)
                    Text("Only Whole Mac").tag(MenuBarStyle.Scope.mac)
                } label: {
                    Text("What CPU and RAM show")
                    Text(scopeWords(settings.value.menuBar))
                }
                Picker("While no job runs", selection: $settings.value.menuBar.idle) {
                    Text("Look the Same").tag(MenuBarStyle.Idle.same)
                    Text("Fade").tag(MenuBarStyle.Idle.dim)
                    Text("Shrink to an Icon").tag(MenuBarStyle.Idle.icon)
                }
                Picker("Show the name of the Mac", selection: $settings.value.menuBar.names) {
                    Text("With Several Macs").tag(MenuBarStyle.Names.automatic)
                    Text("Always").tag(MenuBarStyle.Names.always)
                    Text("Never").tag(MenuBarStyle.Names.never)
                }
                Toggle(isOn: $settings.value.menuBar.colored) {
                    Text("Use colors")
                    Text("Without them, it is black or white like its neighbors.")
                }
                Toggle(isOn: $settings.value.menuBar.marksToDos) {
                    Text("Show a mark when something needs you")
                    Text("For example when a token has to be renewed.")
                }
            }
            Section {
                ForEach($settings.value.panel.rows) { $row in
                    if row.section != .repos || !settings.value.widgets.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                            Image(systemName: row.section.symbol).foregroundStyle(Color.running).frame(width: 18)
                            Text(row.section.title)
                            Spacer()
                            if row.section == .repos { Button("Edit…") { model.go(Place(.widgets)) }.controlSize(.small) }
                            Toggle(row.section.title, isOn: $row.shown).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        }
                        .movable(row, in: $settings.value.panel.rows)
                    }
                }
                if settings.value.panel.rows.contains(where: { $0.section == .recent && $0.shown }) {
                    Picker("Number of last jobs", selection: $settings.value.panel.recentCount) {
                        ForEach([1, 2, 3, 5, 8], id: \.self) { Text("\($0)").tag($0) }
                    }
                }
            } header: {
                Text("Panel")
            } footer: {
                Text("Drag the parts to change their order.")
            }
        }
        .formStyle(.grouped)
        .pickerStyle(.menu)
    }

    private func meter(_ title: String, _ value: Binding<MenuBarStyle.Meter>) -> some View {
        Picker(title, selection: value) {
            Text("Bar").tag(MenuBarStyle.Meter.bar)
            Text("Percent").tag(MenuBarStyle.Meter.percent)
            Text("Off").tag(MenuBarStyle.Meter.off)
        }
    }

    private func scopeWords(_ style: MenuBarStyle) -> String {
        switch style.scope {
        case .both: "Bright is what the jobs use, dim is the whole Mac."
        case .jobs: "Only what the job VMs use."
        case .mac: "Everything on the Mac, with the jobs."
        }
    }
}

extension PanelStyle.Section {
    var title: String {
        switch self {
        case .usage: "CPU and RAM"
        case .running: "Running jobs"
        case .repos: "Repository widgets"
        case .recent: "Last jobs"
        case .history: "Last 14 days"
        }
    }

    var symbol: String {
        switch self {
        case .usage: Icon.chip.symbol
        case .running: Icon.job.symbol
        case .repos: Icon.widgets.symbol
        case .recent: "checkmark.circle.fill"
        case .history: "chart.bar.fill"
        }
    }
}

/// The item as it looks with jobs and without, on a piece of menu bar.
private struct Preview: View {
    var settings: AppSettings
    var links: [MachineLink]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let names = links.filter(\.machine.inMenuBar).map(\.name)
        let marks = MenuBarLayout.marks(links, settings.widgets)
        let resting = marks.map { MenuBarLayout.Mark(name: $0.name, result: $0.result == .running ? .success : $0.result) }
        HStack(spacing: 0) {
            sample("With jobs", names, marks) { _ in
                .init(busy: 1, slots: 2, cpu: Usage(mac: 0.62, jobs: 0.4), memory: Usage(mac: 0.55, jobs: 0.2))
            }
            Divider()
            sample("Without jobs", names, resting) { _ in
                .init(busy: 0, slots: 2, cpu: Usage(mac: 0.08, jobs: 0), memory: Usage(mac: 0.34, jobs: 0))
            }
        }
        .frame(height: 96)
    }

    private func sample(_ title: String, _ names: [String], _ marks: [MenuBarLayout.Mark], _ reading: @escaping (String) -> MenuBarLayout.Source.Reading) -> some View {
        let sources = (names.isEmpty ? ["Mac"] : names).map { MenuBarLayout.Source(name: $0, reading: reading($0)) }
        let layout = MenuBarLayout(sources, marks: marks, style: settings.menuBar)
        return VStack(spacing: 14) {
            Image(nsImage: MenuBarImage(layout: layout, inks: settings.menuBar.colored ? Paint.shared.inks : nil).image)
                // An image keeps the colors of its first drawing.
                .id(scheme)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
                .scaleEffect(1.6)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth, value: settings)
    }
}

import RunnerKit
import SwiftUI

/// The tiles for single repositories, as the panel shows them. A click on one
/// brings up what can be changed about it.
struct WidgetsPage: View {
    let model: AppModel
    @State private var chosen: RepoWidget.ID?

    private struct Choice: Identifiable {
        var id: RepoWidget.ID
        var name: String
    }

    private var links: [MachineLink] { model.fleet.links }
    private var widgets: [RepoWidget] { model.settings.value.widgets.known(to: links) }

    private func choices(_ link: MachineLink) -> [Choice] {
        (link.snapshot?.repos ?? []).map { Choice(id: RepoWidget.ID(machine: link.id, repo: $0.id), name: $0.name) }
    }

    private func unused(_ link: MachineLink) -> [Choice] {
        choices(link).filter { choice in !widgets.contains { $0.id == choice.id } }
    }

    var body: some View {
        Group {
            if let widget = widgets.first(where: { $0.id == chosen }) ?? widgets.first { editor(widget) } else { nothing.wholePage() }
        }
        .task { model.settings.value.widgets = widgets }
    }

    // MARK: With widgets

    private func editor(_ widget: RepoWidget) -> some View {
        Form {
            Section {
                VStack(spacing: 14) {
                    ForEach(links.filter { !widgets.of($0.id).isEmpty }) { link in grid(link, chosen: widget.id) }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                if links.contains(where: { !unused($0).isEmpty }) { addMenu("Add Widget", symbol: "plus") }
            } footer: {
                Text("Click a widget to change it. Drag it to give it another place.")
            }
            if let name = choices(on: widget.id.machine).first(where: { $0.id == widget.id })?.name { options(widget, name: name) }
        }
        .formStyle(.grouped)
    }

    private func choices(on machine: Machine.ID) -> [Choice] { model.fleet[machine].map(choices) ?? [] }

    private func grid(_ link: MachineLink, chosen current: RepoWidget.ID) -> some View {
        VStack(spacing: 8) {
            if links.count > 1 { Text(link.name).font(.subheadline).foregroundStyle(.secondary) }
            if link.snapshot != nil {
                RepoGrid(widgets: widgets.of(link.id), link: link) { tile in
                    let isChosen = tile.widget.id == current
                    tile
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.accentColor, lineWidth: isChosen ? 2.5 : 0)
                        }
                        .movable(tile.widget, in: order(link))
                        .onTapGesture { withAnimation(.snappy) { chosen = tile.widget.id } }
                        .accessibilityAction { chosen = tile.widget.id }
                        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
                }
                .frame(width: PanelView.width)
            } else {
                Text("Its widgets show up as soon as it is back.").foregroundStyle(.secondary)
            }
        }
    }

    /// The widgets of one Mac. Those of the other Macs stay where they are.
    private func order(_ link: MachineLink) -> Binding<[RepoWidget]> {
        Binding {
            widgets.of(link.id)
        } set: { moved in
            var next = moved.makeIterator()
            model.settings.value.widgets = widgets.compactMap { $0.id.machine == link.id ? next.next() : $0 }
        }
    }

    private func options(_ widget: RepoWidget, name: String) -> some View {
        @Bindable var settings = model.settings
        let value = Binding {
            widget
        } set: { new in
            withAnimation(.snappy) { settings.value.widgets = widgets.map { $0.id == new.id ? new : $0 } }
        }
        return Section(name) {
            SettingRow("Name", "Only on this widget and in the menu bar.") { CommitField(title: "Name", prompt: name.repoName, text: value.title) }
            Picker("Size", selection: value.size) {
                Text("Small").tag(RepoWidget.Size.small)
                Text("Wide").tag(RepoWidget.Size.wide)
            }
            .pickerStyle(.segmented)
            Picker("Number", selection: value.figure) {
                Text("Jobs That Passed").tag(RepoWidget.Figure.passed)
                Text("Average Time").tag(RepoWidget.Figure.time)
                Text("Number of Jobs").tag(RepoWidget.Figure.count)
                Divider()
                Text("Off").tag(RepoWidget.Figure.off)
            }
            Picker("Chart", selection: value.chart) {
                Text("Last 10 Jobs").tag(RepoWidget.Chart.jobs)
                Text("Last 14 Days").tag(RepoWidget.Chart.days)
                Divider()
                Text("Off").tag(RepoWidget.Chart.off)
            }
            Toggle(isOn: value.inMenuBar) {
                Text("Show in the menu bar")
                Text("A mark says how the last job ended, or that one is running.")
            }
            HStack {
                Spacer()
                RiskyButton("Remove Widget") {
                    withAnimation(.snappy) { settings.value.widgets = widgets.filter { $0.id != widget.id } }
                }
            }
        }
        .id(widget.id)
    }

    // MARK: Adding

    private func add(_ choices: [Choice]) {
        withAnimation(.snappy) { model.settings.value.widgets.add(choices.map(\.id)) }
        chosen = choices.last?.id
    }

    private func addMenu(_ title: String, symbol: String) -> some View {
        let open = links.filter { !unused($0).isEmpty }
        let all = open.flatMap(unused)
        return Menu {
            ForEach(open) { link in
                Section(open.count > 1 ? link.name : "") {
                    ForEach(unused(link)) { choice in Button(choice.name) { add([choice]) } }
                }
            }
            if all.count > 1 {
                Divider()
                Button("All \(all.count) Repositories") { add(all) }
            }
        } label: {
            Label(title, systemImage: symbol)
        }
        .menuStyle(.button).buttonStyle(.bordered).menuIndicator(.hidden).fixedSize()
    }

    // MARK: Without widgets

    @ViewBuilder private var nothing: some View {
        let all = links.flatMap(choices)
        if all.count > 1 {
            EmptyPage(title: "See how each repository runs", detail: "Put a small widget for a repository in the panel, and a mark in the menu bar. You choose what each one shows.") {
                example
            } actions: {
                Button("Add All \(all.count)") { add(all) }.buttonStyle(.borderedProminent)
                addMenu("Add One", symbol: "plus")
            }
        } else if links.contains(where: { $0.snapshot != nil }) {
            EmptyPage(
                title: all.isEmpty ? "No repository yet" : "For two repositories or more",
                detail: all.isEmpty ? "Add two or more, and each can get its own widget in the panel."
                    : "With one repository, the panel already shows all there is. Add a second one, and each can get its own widget."
            ) {
                IconTile(icon: .widgets, size: 56)
            } actions: {
                if links.contains(where: { $0.machine.route == .thisMac }) {
                    Button("Add Repositories…") { model.go(to: Destination(Place(.repos), on: links.first { $0.machine.route == .thisMac }?.id)) }
                        .buttonStyle(.borderedProminent)
                }
                Button("Watch Another Mac…") { model.go(Place(.machines)) }
            }
        } else {
            EmptyPage(title: "No runner to pick from", detail: "The repositories show up here as soon as a Mac with a runner is connected.") {
                IconTile(icon: .widgets, size: 56)
            } actions: {
                Button("Show Macs") { model.go(Place(.machines)) }.buttonStyle(.borderedProminent)
            }
        }
    }

    /// Two widgets with real numbers.
    @ViewBuilder private var example: some View {
        if let link = links.first(where: { choices($0).count > 1 }) ?? links.first(where: { !choices($0).isEmpty }) {
            RepoGrid(widgets: choices(link).prefix(2).map { RepoWidget($0.id) }, link: link) { $0 }
                .frame(width: PanelView.width).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

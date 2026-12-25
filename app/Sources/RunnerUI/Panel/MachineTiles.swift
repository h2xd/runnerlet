import RunnerKit
import RunnerWire
import SwiftUI

/// All tiles of one Mac.
struct MachineTiles: View {
    let link: MachineLink
    let model: AppModel
    let isOpen: Bool
    let toggle: (() -> Void)?

    var body: some View {
        HeaderTile(link: link, model: model, isOpen: isOpen, toggle: toggle)
        if isOpen {
            Group {
                if let failure = link.failure {
                    FailureTile(link: link, failure: failure, model: model)
                } else if let now = link.snapshot {
                    let toDos = link.toDos(model.settings.value)
                    if !toDos.isEmpty { ToDoTile(toDos: toDos, link: link, model: model) }
                    if !now.notices.isEmpty { NoticesTile(problems: now.notices, link: link, model: model) }
                    if let pause = now.pause { Tile { PauseNotice(pause: pause, link: link, model: model, isSmall: true) } }
                    if let note = model.note(about: link) { Tile { NoteRow(note: note, isNarrow: true).font(.system(size: 11)) } }
                    ForEach(model.settings.value.panel.rows.filter(\.shown)) { row in
                        section(row.section, now)
                    }
                }
            }
            .transition(.opacity.combined(with: .scale(0.97, anchor: .top)))
        }
    }

    @ViewBuilder private func section(_ section: PanelStyle.Section, _ now: Snapshot) -> some View {
        switch section {
        case .usage: UsageTiles(now: now)
        case .running:
            if !now.running.isEmpty {
                RunningTile(jobs: now.running, link: link, model: model)
            } else if let rest = Resting(now, link: link, model: model, isSmall: true) {
                Tile { rest }
            }
        case .repos:
            RepoGrid(widgets: model.settings.value.widgets.of(link.id), link: link) { tile in
                TileButton("Show the jobs of \(tile.repo.name)") { model.open(Place(.jobs, repo: tile.repo.id), on: link) } label: { tile }
            }
        case .recent:
            RecentTiles(now: now, link: link, model: model)
        case .history:
            if now.stats.total > 0 { HistoryTile(now: now) }
        }
    }
}

/// A tile that opens something in the window. It lights up while it is
/// pointed at.
struct TileButton<Label: View>: View {
    let help: String
    let action: () -> Void
    let label: Label
    @State private var isPointed = false

    init(_ help: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) { (self.help, self.action, self.label) = (help, action, label()) }

    var body: some View {
        Button(action: action) {
            label
                .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.primary.opacity(isPointed ? 0.07 : 0)).allowsHitTesting(false) }
                .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .onHover { isPointed = $0 }
        .animation(.snappy(duration: 0.15), value: isPointed)
        .help(help)
    }
}

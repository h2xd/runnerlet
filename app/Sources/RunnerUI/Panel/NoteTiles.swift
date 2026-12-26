import RunnerKit
import RunnerWire
import SwiftUI

struct ToDoTile: View {
    private static let shown = 2

    let toDos: [ToDo]
    let link: MachineLink
    let model: AppModel

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("Needs you").font(.system(size: 12, weight: .semibold))
                    CountBadge(count: toDos.count)
                    Spacer()
                    if toDos.count > Self.shown {
                        Button("Show All") { model.open(Place(.overview), on: link) }.buttonStyle(.link).font(.system(size: 11))
                    }
                }
                ForEach(toDos.prefix(Self.shown)) { ToDoRow(toDo: $0, link: link, model: model, isSmall: true, isFirst: $0.id == toDos.first?.id) }
            }
        }
        .animation(.smooth, value: toDos)
    }
}

struct NoticesTile: View {
    private static let shown = 2

    let problems: [Problem]
    let link: MachineLink
    let model: AppModel

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(problems.prefix(Self.shown)) { ProblemRow(problem: $0, link: link, model: model, isSmall: true) }
                if problems.count > Self.shown {
                    Button("Show \(problems.count - Self.shown) More") { model.open(Place(.overview), on: link) }.buttonStyle(.link)
                }
            }
            .font(.system(size: 11))
        }
    }
}

/// Limits that fit better, or a new version. It only stands there, and goes
/// when the user says so.
struct HintTile: View {
    let title: String
    let detail: String
    var help = "Show the limits"
    var putAway = "Hide this hint until the limits change"
    let open: () -> Void
    let hide: () -> Void
    @State private var isPointed = false

    var body: some View {
        TileButton(help, action: open) {
            Tile {
                HStack(spacing: 9) {
                    Image(systemName: Icon.hint.symbol).font(.system(size: 14)).foregroundStyle(.secondary).frame(width: 24).accessibilityLabel("Hint")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12, weight: .medium))
                        Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.9)
                }
            }
        }
        .accessibilityAction(named: "Hide This Hint", hide)
        .overlay(alignment: .trailing) {
            if isPointed {
                Button("Hide this hint", systemImage: "xmark", action: hide)
                    .labelStyle(.iconOnly).font(.system(size: 9, weight: .bold)).buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.small)
                    .padding(.trailing, 12).help(putAway)
                    .transition(.scale(0.6).combined(with: .opacity))
            }
        }
        .onHover { inside in withAnimation(.snappy(duration: 0.15)) { isPointed = inside } }
    }
}

struct FailureTile: View {
    let link: MachineLink
    let failure: LinkFailure
    let model: AppModel

    var body: some View {
        let outage = Outage(failure, of: link, engine: model.engine)
        Tile {
            VStack(alignment: .leading, spacing: 10) {
                Text(outage.detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) { OutageActions(failure: failure, link: link, model: model, isSmall: true) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }
}

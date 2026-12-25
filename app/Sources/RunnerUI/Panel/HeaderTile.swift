import RunnerKit
import RunnerWire
import SwiftUI

struct HeaderTile: View {
    let link: MachineLink
    let model: AppModel
    let isOpen: Bool
    let toggle: (() -> Void)?

    var body: some View {
        let state = MachineState(link, engine: model.engine)
        let tile = Tile(padding: 10) {
            HStack(spacing: 10) {
                StateBadge(state: state)
                VStack(alignment: .leading, spacing: 1) {
                    Text(link.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(state.words).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                if let now = link.snapshot, link.isOnline {
                    if isOpen { Slots(busy: now.running.count, slots: now.slots) } else { SmallMeters(now: now) }
                }
                if toggle != nil {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                }
            }
            .animation(.smooth, value: state)
        }
        .contentShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        if let toggle {
            tile.onTapGesture(perform: toggle)
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(isOpen ? "Open" : "Closed")
                .accessibilityAction(.default, toggle)
        } else {
            tile
        }
    }
}

/// One dot for each job that can run at the same time. The free ones are
/// hollow.
struct Slots: View {
    /// More dots than this stand in several rows.
    private static let mostInRow = 8

    var busy: Int
    var slots: Int

    var body: some View {
        Group {
            if max(slots, busy) > Self.mostInRow { DotGrid(busy: busy, all: max(slots, busy)) } else { row }
        }
        .animation(.smooth, value: busy)
        .help("\(busy) of \(slots) slots in use")
        .accessibilityLabel("\(busy) of \(slots) slots in use")
    }

    private var row: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(slots, busy), id: \.self) { slot in
                ZStack { if slot < busy { Circle().fill(Color.running) } else { Circle().strokeBorder(.tertiary, lineWidth: 1.5) } }
                    .frame(width: 9, height: 9)
            }
        }
    }
}

/// Many slots in the room of one row of big dots, drawn at once.
struct DotGrid: View {
    var busy: Int
    var all: Int

    var body: some View {
        let (rows, dot, gap): (Int, CGFloat, CGFloat) = switch all {
        case ...20: (2, 7.5, 3.5)
        case ...36: (3, 6, 3)
        default: (4, 4.5, 2.5)
        }
        let columns = (all + rows - 1) / rows
        Canvas { canvas, _ in
            for slot in 0..<all {
                let place = CGPoint(x: CGFloat(slot % columns) * (dot + gap), y: CGFloat(slot / columns) * (dot + gap))
                let circle = Path(ellipseIn: CGRect(origin: place, size: CGSize(width: dot, height: dot)))
                canvas.fill(circle, with: slot < busy ? .color(.running) : .style(.quaternary))
            }
        }
        .frame(width: CGFloat(columns) * (dot + gap) - gap, height: CGFloat(rows) * (dot + gap) - gap)
    }
}

struct SmallMeters: View {
    var now: Snapshot

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 5) {
            GridRow { Text("CPU"); Meter(usage: now.cpu, color: .cpu) }
            GridRow { Text("RAM"); Meter(usage: now.memory, color: .memory) }
        }
        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        .frame(minWidth: 56, idealWidth: 92, maxWidth: 92)
    }
}

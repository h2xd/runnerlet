import SwiftUI

/// What the things and tasks of the app look like. Each has one symbol, which
/// is flat and seen from the front.
enum Icon {
    case overview, mac, job, images, repo, key, lock, file, prompt, watch, limits, widgets, panel, bell, gear, clock, info, warning, done, globe, install, power, terminal, chip, send, phone, hint, pause

    var symbol: String {
        switch self {
        case .overview: "house.fill"
        case .mac: "macmini.fill"
        case .job: "play.fill"
        case .images: "square.stack.fill"
        case .repo: "book.closed.fill"
        case .key: "key.fill"
        case .lock: "lock.fill"
        case .file: "doc.text.fill"
        case .prompt: "sparkles"
        case .watch: "eye.fill"
        case .limits: "slider.horizontal.3"
        case .widgets: "square.grid.2x2.fill"
        case .panel: "menubar.rectangle"
        case .bell: "bell.fill"
        case .gear: "gearshape.fill"
        case .clock: "clock.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .done: "checkmark"
        case .globe: "globe"
        case .install: "arrow.down.to.line"
        case .power: "power"
        case .terminal: "apple.terminal.fill"
        case .chip: "cpu.fill"
        case .send: "paperplane.fill"
        case .phone: "iphone"
        case .hint: "lightbulb.fill"
        case .pause: "pause.fill"
        }
    }
}

/// The symbol of a thing or a task, white on one plain color. Blue is the
/// usual one, the others say how something is. Round signs are for the state
/// of a Mac or a job.
struct IconTile: View {
    var icon: Icon
    var color = Color.running
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: icon.symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(Color.sign)
            .frame(width: size, height: size)
            .background(color, in: .rect(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

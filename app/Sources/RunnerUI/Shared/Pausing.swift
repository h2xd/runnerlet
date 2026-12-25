import AppKit
import RunnerKit
import RunnerWire
import SwiftUI

// A pause, as the panel, the window and the menu of the menu bar item show it.

/// What a menu offers to pause this Mac, or to end its pause.
struct PauseMenu: View {
    let link: MachineLink
    let model: AppModel

    var body: some View {
        if link.snapshot?.pause != nil {
            Button("Resume", systemImage: "play.fill") { model.resume(link) }
            Divider()
        }
        if let pattern = link.snapshot?.pausePattern {
            Section("Jobs that match “\(pattern)”") { lengths(everything: false) }
            Menu("All Jobs") { lengths(everything: true) }
        } else {
            Section("Hold new jobs") { lengths(everything: false) }
        }
    }

    private func lengths(everything: Bool) -> some View {
        ForEach(PauseLength.allCases) { length in
            Button(length.title()) { model.pause(link, until: length.end(), everything: everything) }
        }
    }
}

/// The same for the menu of the menu bar item, which is one of AppKit.
func pauseMenu(_ link: MachineLink, _ model: AppModel) -> NSMenu {
    func add(_ everything: Bool, to menu: NSMenu) {
        for length in PauseLength.allCases {
            menu.addItem(choice(length.title()) { model.pause(link, until: length.end(), everything: everything) })
        }
    }
    let menu = NSMenu()
    if let pattern = link.snapshot?.pausePattern {
        menu.addItem(.sectionHeader(title: "Jobs that match “\(pattern)”"))
        add(false, to: menu)
        menu.addItem(.separator())
        let all = NSMenuItem(title: "All Jobs", action: nil, keyEquivalent: "")
        all.submenu = NSMenu()
        add(true, to: all.submenu!)
        menu.addItem(all)
    } else {
        add(false, to: menu)
    }
    return menu
}

/// Who waits, until when, and the button that ends it.
struct PauseNotice: View {
    let pause: Pause
    let link: MachineLink
    let model: AppModel
    var isSmall = false

    var body: some View {
        // The header of the panel and of the sidebar has the time then.
        let isNextToState = link.snapshot?.activity == .paused
        Notice(title: pause.title, detail: pause.detail(isNextToState: isNextToState), isSmall: isSmall) {
            IconTile(icon: .pause, color: .attention, size: isSmall ? 30 : 38)
        } actions: {
            if link.machine.route == .thisMac { Button("Resume") { model.resume(link) }.buttonStyle(.bordered) }
        }
    }
}

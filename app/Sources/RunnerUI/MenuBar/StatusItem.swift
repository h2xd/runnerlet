import AppKit
import Observation
import RunnerKit

/// The item in the menu bar. A click opens the panel, a right click a menu.
public final class StatusItem: NSObject {
    private let model: AppModel
    private let panel: PanelController
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var following: Task<Void, Never>?

    public init(model: AppModel) {
        self.model = model
        panel = PanelController(model: model)
        super.init()
        item.autosaveName = "Runnerlet"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        panel.onClose = { [weak self] in self?.item.button?.highlight(false) }
        follow()
    }

    private struct Look: Equatable {
        var layout: MenuBarLayout
        var inks: Inks?
    }

    private func follow() {
        let model = model
        following = Task { [weak self] in
            var last: Look?
            let looks = Observations {
                let settings = model.settings.value
                return Look(layout: MenuBarLayout(model.fleet.links, settings), inks: settings.menuBar.colored ? Paint.shared.inks : nil)
            }
            for await look in looks where look != last {
                // The words change more often than what is to be seen.
                if look.layout.groups != last?.layout.groups || look.inks != last?.inks {
                    self?.item.button?.image = MenuBarImage(layout: look.layout, inks: look.inks).image
                }
                last = look
                self?.item.button?.toolTip = look.layout.words
                self?.item.button?.image?.accessibilityDescription = look.layout.words
            }
        }
    }

    @objc private func clicked() {
        guard let button = item.button else { return }
        if NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            panel.close()
            showMenu()
        } else if panel.isOpen {
            panel.close()
        } else {
            openPanel()
            DispatchQueue.main.async { button.highlight(self.panel.isOpen) }
        }
    }

    public func openPanel() {
        guard let button = item.button, let window = button.window else { return }
        panel.open(below: window.convertToScreen(button.convert(button.bounds, to: nil)), on: window.screen)
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(choice("Overview") { [model] in model.open(Place(.overview)) })
        menu.addItem(choice("Jobs") { [model] in model.open(Place(.jobs)) })
        menu.addItem(.separator())
        if let link = model.myRunner {
            if link.snapshot?.pause != nil {
                menu.addItem(choice("Resume Jobs") { [model] in model.resume(link) })
            } else {
                let pause = NSMenuItem(title: "Pause Jobs", action: nil, keyEquivalent: "")
                pause.submenu = pauseMenu(link, model)
                menu.addItem(pause)
            }
            menu.addItem(.separator())
        }
        menu.addItem(choice("Settings…", key: ",") { [model] in model.open(Place(.general)) })
        menu.addItem(.separator())
        menu.addItem(choice("Quit Runnerlet", key: "q") { [model] in model.quit() })
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }
}

/// A menu item that runs a closure.
func choice(_ title: String, key: String = "", run: @escaping () -> Void) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(Closure.run), keyEquivalent: key)
    let closure = Closure(run)
    item.target = closure
    item.representedObject = closure // the target alone is weak
    return item
}

private final class Closure: NSObject {
    private let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func run() { body() }
}

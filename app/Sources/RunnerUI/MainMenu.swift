import AppKit

/// The menu bar of the window process. It also carries the
/// shortcuts, such as copy and paste in the text fields.
public enum MainMenu {
    public static func make(for model: AppModel) -> NSMenu {
        let menu = NSMenu()
        menu.add("Runnerlet", [
            choice("About Runnerlet") { model.open(Place(.about)) },
            .separator(),
            choice("Settings…", key: ",") { model.open(Place(.general)) },
            .separator(),
            standard("Hide Runnerlet", #selector(NSApplication.hide), "h"),
            standard("Hide Others", #selector(NSApplication.hideOtherApplications), "h", [.command, .option]),
            standard("Show All", #selector(NSApplication.unhideAllApplications)),
            .separator(),
            choice("Quit Runnerlet", key: "q") { model.quit() },
        ])
        menu.add("Edit", [
            standard("Undo", Selector(("undo:")), "z"),
            standard("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            standard("Cut", #selector(NSText.cut), "x"),
            standard("Copy", #selector(NSText.copy(_:)), "c"),
            standard("Paste", #selector(NSText.paste), "v"),
            standard("Select All", #selector(NSText.selectAll), "a"),
        ])
        menu.add("Go", Page.watching.enumerated().map { index, page in
            choice(page.title, key: "\(index + 1)") { model.open(Place(page)) }
        })
        let window = menu.add("Window", [
            standard("Close", #selector(NSWindow.performClose), "w"),
            standard("Minimize", #selector(NSWindow.performMiniaturize), "m"),
            standard("Zoom", #selector(NSWindow.performZoom)),
        ])
        NSApp.windowsMenu = window
        NSApp.helpMenu = menu.add("Help", [
            choice("Set Up This Mac…") {
                // A Mac that only watches others starts with "Run Jobs Here".
                let mine = model.fleet.links.first { $0.machine.route == .thisMac }
                model.open(Place(mine == nil && !model.fleet.links.isEmpty ? .general : .overview), on: mine, for: .setUp)
            },
        ])
        return menu
    }

    private static func standard(_ title: String, _ action: Selector, _ key: String = "", _ keys: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = keys
        return item
    }
}

private extension NSMenu {
    @discardableResult func add(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let part = NSMenu(title: title)
        items.forEach(part.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = part
        addItem(holder)
        return part
    }
}

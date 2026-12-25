import AppKit
import RunnerUI

/// The process with the window and the Dock icon.
final class WindowApp: NSObject, NSApplicationDelegate {
    private let model: AppModel
    private var window: MainWindow?

    init(model: AppModel, showing first: Destination) {
        self.model = model
        super.init()
        model.go(to: first)
        model.showWindow = { [weak self] destination in
            // An open sheet would cover the place. Who only wants to see the window
            // again keeps it, with all that is typed in.
            if destination.errand != nil || destination.place != Place(.overview) { model.errand = nil }
            model.go(to: destination)
            self?.window?.show()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(for: model)
        window = MainWindow(model: model)
        window?.show()
        WindowProcess.onRequest { [weak self] in self?.model.showWindow($0) }
    }

    /// macOS gives a file to either of the two processes.
    func application(_ application: NSApplication, open files: [URL]) { if let file = files.first { model.openFile(file) } }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.isBusy { window?.hide() }
        return WindowProcess.leave(model)
    }

    func applicationDidBecomeActive(_ notification: Notification) { Task { await model.lookAgain() } }
}

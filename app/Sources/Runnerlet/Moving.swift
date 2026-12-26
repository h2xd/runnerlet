import AppKit
import RunnerKit

/// Asks to move the app before it does anything else, when it runs from a
/// place that does not stay.
enum Moving {
    static func ask() async {
        NSApp.activate()
        let question = NSAlert()
        question.messageText = "Move Runnerlet to your Applications folder?"
        question.informativeText = "It runs from the download now. Your jobs need an app that stays, also after a restart."
        question.addButton(withTitle: "Move and Open")
        question.addButton(withTitle: "Quit")
        guard question.runModal() == .alertFirstButtonReturn else { return NSApp.terminate(nil) }
        do {
            await quitOthers()
            let app = try await AppPlace.copy(Bundle.main.bundleURL, to: AppPlace.applications)
            try await open(app)
        } catch {
            let problem = NSAlert()
            problem.messageText = "Runnerlet could not be moved"
            problem.informativeText = "\(error.localizedDescription) Drag it into Applications in Finder, and open it there."
            problem.runModal()
        }
        NSApp.terminate(nil)
    }

    /// After an update, which comes from the window. The new app shows it again.
    static func restart(_ app: URL) async throws {
        await quitOthers()
        try await open(app, WindowProcess.ownArguments + [WindowProcess.updated])
    }

    private static func open(_ app: URL, _ arguments: [String] = []) async throws {
        let how = NSWorkspace.OpenConfiguration()
        how.createsNewApplicationInstance = true
        how.arguments = arguments
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: how)
    }

    /// An older copy that still runs keeps its place in the menu bar.
    private static func quitOthers() async {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
        for app in others { app.terminate() }
        for _ in 0..<50 where others.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .seconds(0.1)) }
    }
}

/// Stands in for the real one while the app is in a place that does not stay.
final class PassingApp: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { Task { await Moving.ask() } }
}

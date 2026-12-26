import AppKit
import RunnerUI

/// The window runs in a second process of the same app. SwiftUI keeps about
/// 100 MB after a window closed, and only the end of a process frees them.
/// So the process in the menu bar stays small.
enum WindowProcess {
    static let flag = "--window"
    /// The app was just updated, and shows its new version.
    static let updated = "--updated"
    private static let show = Notification.Name("local.gh-runner.show")
    private static var running: NSRunningApplication?
    /// What the process shows first, while it starts.
    private static var opening: Destination?
    /// What the user asked for in the meantime.
    private static var next: Destination?

    // MARK: In the menu bar process

    static func open(_ destination: Destination) {
        if opening != nil { return next = destination }
        let words = encode(destination)
        if let running, !running.isTerminated {
            DistributedNotificationCenter.default().postNotificationName(show, object: words, userInfo: nil, deliverImmediately: true)
            running.activate()
            return
        }
        opening = destination
        let how = NSWorkspace.OpenConfiguration()
        how.createsNewApplicationInstance = true
        how.arguments = [flag, words] + ownArguments
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: how) { opened, _ in
            Task { @MainActor in
                let waiting = next == opening ? nil : next
                (running, opening, next) = (opened, nil, nil)
                if let waiting { open(waiting) }
            }
        }
    }

    // MARK: In both, on the way to the next process

    /// What this app was started with, without the parts for one process only.
    static var ownArguments: [String] {
        var arguments = Array(CommandLine.arguments.dropFirst())
        if let flag = arguments.firstIndex(of: flag) { arguments.removeSubrange(flag..<min(flag + 2, arguments.endIndex)) }
        return arguments.filter { $0 != updated }
    }

    // MARK: In the window process

    /// What this process shall show first, or nil in the menu bar process.
    static var firstDestination: Destination? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: flag), arguments.indices.contains(flag + 1) else { return nil }
        return decode(arguments[flag + 1])
    }

    static func onRequest(_ act: @escaping @MainActor @Sendable (Destination) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: show, object: nil, queue: .main) { note in
            guard let words = note.object as? String else { return }
            MainActor.assumeIsolated { if let destination = decode(words) { act(destination) } }
        }
    }

    // MARK: In both

    /// Lets this process end after work that must not stop halfway.
    static func leave(_ model: AppModel) -> NSApplication.TerminateReply {
        guard model.isBusy else { return .terminateNow }
        Task {
            await model.finishWork()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    static func quitAll() {
        if let id = Bundle.main.bundleIdentifier {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) where app != .current { app.terminate() }
        }
        NSApp.terminate(nil)
    }

    private static func encode(_ destination: Destination) -> String {
        (try? JSONEncoder().encode(destination)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static func decode(_ words: String) -> Destination? {
        try? JSONDecoder().decode(Destination.self, from: Data(words.utf8))
    }
}

import Foundation
import RunnerWire

/// The agent of launchd that keeps this engine running. When the user moves the
/// app to the Trash, nobody but the engine is left to take it away. Otherwise jobs
/// would go on without an app to stop them, and after the next login launchd would
/// try a program that is gone, again and again.
struct OwnAgent: Sendable {
    /// Long enough for an update, which takes the old app away first.
    private static let patience = 5

    var label: String
    var plist: URL
    /// Leads to the engine in the app.
    var link: URL

    /// Nil when it was not the agent of this data folder that started the program,
    /// such as in Terminal or in a test.
    init?(
        of paths: EnginePaths, label: String? = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"],
        agents: URL = .libraryDirectory.appending(path: "LaunchAgents", directoryHint: .isDirectory)
    ) {
        guard let label, !label.isEmpty else { return nil }
        let plist = agents.appending(path: "\(label).plist")
        guard let job = NSDictionary(contentsOf: plist), job["Label"] as? String == label,
              (job["ProgramArguments"] as? [String])?.contains(paths.link.path) == true else { return nil }
        (self.label, self.plist, link) = (label, plist, paths.link)
    }

    /// Whether the link is there, but not the app that it leads to.
    var isAlone: Bool {
        let files = FileManager.default
        return (try? files.destinationOfSymbolicLink(atPath: link.path)) != nil && !files.fileExists(atPath: link.path)
    }

    /// Returns when the app is gone for good, or when the task is cancelled.
    func waitUntilAlone(_ clock: any EngineClock = SystemClock()) async {
        var looks = 0
        while looks < Self.patience, !Task.isCancelled {
            try? await clock.sleep(for: .minutes(1))
            looks = isAlone ? looks + 1 : 0
        }
    }

    /// launchd then ends this program.
    func remove(launchctl: URL = URL(filePath: "/bin/launchctl")) async {
        try? FileManager.default.removeItem(at: plist)
        _ = try? await withTimeout(.seconds(10)) { try await Command(executable: launchctl, arguments: ["bootout", "gui/\(getuid())/\(label)"]).run() }
    }
}

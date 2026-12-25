import Foundation

/// What both the app and the engine know about Apple's `container` tool.
public enum AppleTool {
    /// The one that Runnerlet was made and tried with.
    public static let version = "1.7.1"
    /// The first time, it also gets the Linux kernel for the VMs.
    public static let start = ["system", "start", "--enable-kernel-install"]
    /// The kernel is large, and a connection can be slow.
    public static let startLimit: Duration = .seconds(15 * 60)

    /// Apple's builder wants Rosetta, and hangs on a Mac that does not have it.
    /// The images here are for ARM only, so it can go without. Settings that
    /// are there already stay as they are.
    public static func turnOffRosetta(home: URL = .homeDirectory) throws {
        let folder = home.appending(path: ".config/container", directoryHint: .isDirectory)
        let file = folder.appending(path: "config.toml")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "[build]\nrosetta = false\n".write(to: file, atomically: true, encoding: .utf8)
    }
}

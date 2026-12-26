import Foundation

/// Where the app lies. From a disk image it would leave with the disk, and macOS
/// runs a download that nobody moved from a hidden copy. The engine in it has to
/// stay, so the app moves first. Both places are read-only, and no other is.
public enum AppPlace {
    public static func isPassing(_ app: URL) -> Bool {
        var disk = statfs()
        return statfs(app.path, &disk) == 0 && disk.f_flags & UInt32(MNT_RDONLY) != 0
    }

    /// The user allowed the app in System Settings. macOS would ask for the engine in
    /// it once more, when launchd starts it and nobody knows what it is.
    public static func clearMark(of engine: URL) { removexattr(engine.path, mark, 0) }

    /// The app may not change itself when another user of the Mac put it there.
    public static func hasMark(_ engine: URL) -> Bool { getxattr(engine.path, mark, nil, 0, 0, 0) >= 0 }

    private static let mark = "com.apple.quarantine"

    /// A user who may not write to the common folder has one of their own.
    public static var applications: URL {
        let common = URL(filePath: "/Applications", directoryHint: .isDirectory)
        return FileManager.default.isWritableFile(atPath: common.path) ? common : .homeDirectory.appending(path: "Applications", directoryHint: .isDirectory)
    }

    /// Copies the app. One with the same name goes to the Trash, but only after
    /// the new one is complete. The user has allowed this very app already, so
    /// the copy does not have to be allowed again.
    public static func copy(
        _ app: URL, to folder: URL, named name: String? = nil, throwAway: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) async throws -> URL {
        let files = FileManager.default
        let place = folder.appending(path: name ?? app.lastPathComponent, directoryHint: .isDirectory)
        let new = folder.appending(path: ".\(UUID().uuidString).app", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: new) }
        let result = await Shell.run("/usr/bin/ditto", "--noqtn", "--norsrc", "--noextattr", app.path, new.path)
        guard result.status == 0 else { throw EngineService.Problem(sentence: "The app could not be copied. \(result.lastLine)") }
        if files.fileExists(atPath: place.path) { try throwAway(place) }
        try files.moveItem(at: new, to: place)
        return place
    }
}

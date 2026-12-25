import Foundation
import RunnerWire

/// Which other Macs get in, and what for. The list is the file with the keys
/// that sshd accepts, so there is no second one that could say otherwise. The
/// lines of the user stay as they are.
struct GuestBook: Sendable {
    /// `~/.ssh/authorized_keys`.
    let file: URL
    /// The engine that a guest reaches.
    let paths: EnginePaths

    static func ofThisUser(_ paths: EnginePaths) -> GuestBook {
        GuestBook(file: .homeDirectory.appending(path: ".ssh/authorized_keys"), paths: paths)
    }

    func guests(at now: Date) throws -> [GuestList.Guest] {
        try lines().compactMap(Self.guest).filter { $0.isWelcome(at: now) }
    }

    /// The key opens the door only to trade it, and only until `end`.
    func invite(_ id: UUID, key: SSHKey, until end: Date, at now: Date) throws {
        let line = "restrict,expiry-time=\"\(Self.words(for: end))\",\(command("welcome", "--guest", id.uuidString, "--keys", file.path)) \(key.text) runnerlet-invitation \(id)"
        try change { $0 = Self.withoutOld($0, at: now) + [line] }
    }

    /// Trades the key of an invitation for the one that the guest keeps. That
    /// one can start the bridge and nothing else.
    func welcome(_ id: UUID, key: SSHKey, name: String, at now: Date) throws {
        let name = Self.tidy(name)
        let line = "restrict,\(command("bridge")) \(key.text) runnerlet-guest \(id) \(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"
        try change { lines in
            let place = lines.firstIndex { Self.guest($0).map { $0.id == id && $0.name == nil && $0.isWelcome(at: now) } ?? false }
            guard let place else { throw Invalid("This invitation was used already, or it is too old.") }
            lines[place] = line
        }
    }

    func remove(_ id: UUID, at now: Date) throws {
        try change { $0 = Self.withoutOld($0, at: now).filter { Self.guest($0)?.id != id } }
    }

    // MARK: Lines

    private static func guest(_ line: String) -> GuestList.Guest? {
        guard !line.hasPrefix("#"), let match = line.firstMatch(of: /\srunnerlet-(invitation|guest) ([0-9A-F-]{36})(?: ([A-Za-z0-9%]*))?\s*$/),
              let id = UUID(uuidString: String(match.2))
        else { return nil }
        guard match.1 == "invitation" else { return .init(id: id, name: match.3.flatMap { String($0).removingPercentEncoding } ?? "") }
        let end = line.firstMatch(of: /expiry-time="(\d{14}Z)"/).flatMap { try? Date(String($0.1), strategy: time) }
        return .init(id: id, expiresAt: end ?? .distantPast)
    }

    private static func withoutOld(_ lines: [String], at now: Date) -> [String] { lines.filter { guest($0)?.isWelcome(at: now) ?? true } }

    /// The form that sshd reads: 20261223180000Z.
    private static let time = Date.ParseStrategy(
        format: "\(year: .padded(4))\(month: .twoDigits)\(day: .twoDigits)\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)Z",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt)

    private static func words(for date: Date) -> String {
        date.formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted)).replacing("T", with: "")
    }

    /// A name of another Mac comes from outside.
    private static func tidy(_ name: String) -> String {
        String(name.components(separatedBy: .controlCharacters).joined().prefix(60)).trimmingCharacters(in: .whitespaces)
    }

    /// What sshd starts for a key, whatever the guest asks for.
    private func command(_ words: String...) -> String {
        let all = [paths.link.path] + words + ["--data-dir", paths.data.path]
        let shell = all.map { "'\($0.replacing("'", with: #"'\''"#))'" }.joined(separator: " ")
        return Self.bytes(of: "command=\"\(shell.replacing("\"", with: #"\""#))\"")
    }

    // MARK: The file

    // Read as Latin 1, which has a letter for each byte, so lines in any
    // encoding survive. A path in an own line has to go the same way.

    private static func bytes(of text: String) -> String { String(data: Data(text.utf8), encoding: .isoLatin1) ?? "" }

    private func lines() throws -> [String] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let text = String(data: try Data(contentsOf: file), encoding: .isoLatin1) ?? ""
        return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// One change at a time: a guest comes in through a program of its own.
    private func change(_ edit: (inout [String]) throws -> Void) throws {
        let files = FileManager.default
        let folder = file.deletingLastPathComponent()
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let lock = open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard lock >= 0, flock(lock, LOCK_EX) == 0 else { throw Invalid("The folder \(folder.path) cannot be opened.") }
        defer { close(lock) }

        let old = try lines()
        var new = old
        if new.last == "" { new.removeLast() }
        try edit(&new)
        if !new.isEmpty { new.append("") }
        guard new != old else { return }
        // It may be a link into a folder with the settings of the user.
        let target = file.resolvingSymlinksInPath()
        let mode = try? files.attributesOfItem(atPath: target.path)[.posixPermissions]
        let copy = target.deletingLastPathComponent().appending(path: ".\(target.lastPathComponent).\(UUID())")
        guard let data = new.joined(separator: "\n").data(using: .isoLatin1),
              files.createFile(atPath: copy.path, contents: data, attributes: [.posixPermissions: mode ?? 0o600]), rename(copy.path, target.path) == 0
        else {
            try? files.removeItem(at: copy)
            throw Invalid("The file \(target.path) cannot be written.")
        }
    }
}

extension GuestList.Guest {
    fileprivate func isWelcome(at now: Date) -> Bool { expiresAt.map { $0 > now } ?? true }
}

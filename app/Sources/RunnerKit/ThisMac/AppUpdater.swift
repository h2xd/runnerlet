import CryptoKit
import Foundation
import Observation
import RunnerWire

/// The number of a release. A copy that somebody built has the time behind it,
/// and counts as the release that it was made from.
public struct AppVersion: Comparable, Sendable {
    private let numbers: [Int]

    public init?(_ words: String) {
        guard let match = words.wholeMatch(of: /([0-9]{1,4})\.([0-9]{1,4})\.([0-9]{1,4})(-[0-9]{1,12})?/) else { return nil }
        numbers = [match.1, match.2, match.3].compactMap { Int($0) }
    }

    public static func < (one: Self, other: Self) -> Bool { one.numbers.lexicographicallyPrecedes(other.numbers) }

    /// Whether both are known and the first is the older one.
    public static func isOlder(_ one: String, than other: String) -> Bool {
        guard let one = AppVersion(one), let other = AppVersion(other) else { return false }
        return one < other
    }
}

/// Looks for a new version of this app, and puts it in the place of this one
/// after a click of the user. Nothing is downloaded before.
@MainActor @Observable
public final class AppUpdater {
    public enum Step: Equatable, Sendable {
        case look
        /// From 0 to 1.
        case download(Double)
        case check, install, restart
    }

    /// Nil while nothing goes on.
    public private(set) var step: Step?
    public var problem: String?
    /// Nil when this copy may not replace itself, such as one for development.
    public let app: URL?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let actions: Actions

    /// What it does to the world outside, so that a test can stand in for it.
    struct Actions: Sendable {
        var find: @Sendable () async throws -> AppUpdate = { try await AppUpdate.newest() }
        var download: @Sendable (AppUpdate, URL, @escaping @Sendable (Double) -> Void) async throws -> Void = { try await $0.download(to: $1, progress: $2) }
        /// Gets the disk image, a folder for the disk, and the app that runs.
        /// Returns the new app.
        var check: @Sendable (AppUpdate, URL, URL, URL) async throws -> URL = { try await $0.check($1, disk: $2, replacing: $3) }
        var install: @Sendable (URL, URL) async throws -> URL = { try await AppPlace.copy($0, to: $1.deletingLastPathComponent(), named: $1.lastPathComponent) }
        var eject: @Sendable (URL) async -> Void = { _ = await Shell.run("/usr/bin/hdiutil", "detach", "-quiet", "-force", $0.path) }
    }

    public convenience init(app: URL?) { self.init(app: app, Actions()) }
    init(app: URL?, _ actions: Actions) { (self.app, self.actions) = (app, actions) }

    /// For pictures, which show it in one moment of its work.
    public convenience init(showing step: Step?) {
        self.init(app: URL(filePath: "/Applications/Runnerlet.app"))
        self.step = step
    }

    /// The number of the newest release. Nil when it is not known, and then
    /// `problem` says why.
    public func look() async -> String? {
        guard step == nil else { return nil }
        (step, problem) = (.look, nil)
        defer { step = nil }
        do { return try await actions.find().version } catch {
            problem = Self.words(error)
            return nil
        }
    }

    /// `restart` opens the new app, and `leave` ends this process.
    public func install(over version: String, restart: @escaping @MainActor (URL) async throws -> Void, leave: @escaping @MainActor () -> Void) {
        guard work == nil, step == nil, let app else { return }
        (step, problem) = (.download(0), nil)
        work = Task {
            var isDone = false
            do {
                let place = try await bring(over: version, app)
                step = .restart
                do { try await restart(place) } catch {
                    throw EngineService.Problem(sentence: "The new version is installed, but it did not open. Quit Runnerlet and open it again.")
                }
                isDone = true
            } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {} catch { problem = Self.words(error) }
            (step, work) = (nil, nil)
            if isDone { leave() }
        }
    }

    /// Until the download is there. After that it takes a moment only.
    public var canCancel: Bool { if case .download = step { true } else { false } }

    public func cancel() { if canCancel { work?.cancel() } }

    private func bring(over version: String, _ app: URL) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "runnerlet-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let (file, disk) = (folder.appending(path: "Runnerlet.dmg"), folder.appending(path: "disk", directoryHint: .isDirectory))
        let update = try await actions.find()
        guard AppVersion.isOlder(version, than: update.version) else { throw EngineService.Problem(sentence: "There is no newer version.") }
        try await actions.download(update, file) { part in
            Task { @MainActor in if case .download = self.step { self.step = .download(part) } }
        }
        try Task.checkCancellation()
        step = .check
        do {
            let new = try await actions.check(update, file, disk, app)
            step = .install
            let place = try await actions.install(new, app)
            await actions.eject(disk)
            return place
        } catch {
            await actions.eject(disk)
            throw error
        }
    }

    private static func words(_ error: any Error) -> String { (error as? EngineService.Problem)?.sentence ?? error.localizedDescription }
}

/// A release of this app on GitHub.
struct AppUpdate: Equatable, Sendable {
    var version: String
    var file: URL
    /// The signature lies next to the disk image.
    var seal: URL

    private static let release = URL(string: "https://api.github.com/repos/h2xd/runnerlet/releases/latest")!
    private static let downloads = "https://github.com/h2xd/runnerlet/releases/download/"

    /// Asks past the cache, because a release can be a minute old.
    static func newest() async throws -> AppUpdate {
        let (data, answer) = try await URLSession.shared.data(for: URLRequest(url: release, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw EngineService.Problem(sentence: "GitHub does not say which version is the newest. Try again later.") }
        return try from(data)
    }

    /// Reads the answer of GitHub about a release. The first one had no
    /// signature, so only the download asks for it.
    static func from(_ answer: Data) throws -> AppUpdate {
        struct Release: Decodable { var tag_name: String }
        guard let tag = (try? JSONDecoder().decode(Release.self, from: answer))?.tag_name, tag.hasPrefix("v"), !tag.contains("-"), AppVersion(String(tag.dropFirst())) != nil
        else { throw EngineService.Problem(sentence: "The newest release has no number that this app knows.") }
        let file = URL(string: "\(downloads)\(tag)/Runnerlet.dmg")!
        return AppUpdate(version: String(tag.dropFirst()), file: file, seal: file.appendingPathExtension("signature"))
    }

    func download(to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await fetch(seal, to: Self.seal(of: file), "This release has no signature, so the app does not install it.") { _ in }
        try await fetch(self.file, to: file, "GitHub did not send the new version. Try again later.", progress)
    }

    private func fetch(_ url: URL, to file: URL, _ problem: String, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let (part, answer) = try await URLSession.shared.download(from: url, delegate: DownloadWatcher(progress))
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: part)
            throw EngineService.Problem(sentence: problem)
        }
        try FileManager.default.moveItem(at: part, to: file)
    }

    static func seal(of file: URL) -> URL { file.appendingPathExtension("signature") }

    /// Looks at the signature before anything opens the file. The number comes
    /// from the app inside, so an old release with a new name does not pass.
    func check(_ file: URL, disk: URL, replacing app: URL, key: String = UpdateSeal.publicKey) async throws -> URL {
        let seal = (try? String(contentsOf: Self.seal(of: file), encoding: .utf8)) ?? ""
        guard UpdateSeal.fits(seal, sha256: try await ToolPackage.sha256(of: file), key: key) else {
            throw EngineService.Problem(sentence: "The signature of the new version is wrong, so the app did not install it.")
        }
        let opened = await Shell.run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", disk.path, file.path)
        guard opened.status == 0 else { throw EngineService.Problem(sentence: "The new version could not be opened. \(opened.lastLine)") }
        let new = disk.appending(path: "Runnerlet.app", directoryHint: .isDirectory)
        guard await Shell.run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path).status == 0,
              let (mine, its) = (Self.facts(app), Self.facts(new)) as? ([String: Any], [String: Any]),
              let id = mine["CFBundleIdentifier"] as? String, its["CFBundleIdentifier"] as? String == id,
              its["CFBundleShortVersionString"] as? String == version
        else { throw EngineService.Problem(sentence: "The download is not Runnerlet \(version), so the app did not install it.") }
        if let system = its["LSMinimumSystemVersion"] as? String, !Self.runs(on: system) {
            throw EngineService.Problem(sentence: "Runnerlet \(version) needs macOS \(system). Update macOS first.")
        }
        return new
    }

    private static func facts(_ app: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    static func runs(on system: String) -> Bool {
        let parts = system.split(separator: ".").compactMap { Int($0) } + [0, 0, 0]
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2]))
    }
}

/// The signature of a release. The private key is only in the keychain of the
/// Mac that makes the releases, so whoever takes over the page on GitHub still
/// cannot send an update to anybody.
public enum UpdateSeal {
    /// From `Gallery - <folder> update-key`. With another one, no app that is
    /// out there takes an update any more.
    public static let publicKey = "lAUKK1IXvdf6EM3Ngms20Ar2gTOIbuFie/7PL6VvkjE="

    /// Says what it is for, so that no other signature can stand in.
    private static func message(_ sha256: String) -> Data { Data("Runnerlet update \(sha256)".utf8) }

    public static func make(sha256: String, key: Curve25519.Signing.PrivateKey) throws -> String {
        try key.signature(for: message(sha256)).base64EncodedString()
    }

    public static func fits(_ seal: String, sha256: String, key: String = publicKey) -> Bool {
        guard let bytes = Data(base64Encoded: key), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
              let signature = Data(base64Encoded: seal.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        return key.isValidSignature(signature, for: message(sha256))
    }
}

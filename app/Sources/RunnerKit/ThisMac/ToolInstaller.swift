import CryptoKit
import Foundation
import Observation
import RunnerWire

/// Brings Apple's container tool to this Mac: gets the installer from Apple's
/// releases, checks that Apple made it, runs it and starts the service. macOS
/// asks for the password on the way.
@MainActor @Observable
public final class ToolInstaller {
    public enum Step: Equatable, Sendable {
        /// From 0 to 1.
        case download(Double)
        case check, install, start
    }

    /// Nil while nothing goes on.
    public private(set) var step: Step?
    /// Why the last try ended without the tool or its service.
    public var problem: String?
    /// Whether the tool is there by now, so that another try only starts the
    /// service.
    public private(set) var lacksOnlyService = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let actions: Actions

    /// What it does to the world outside, so that a test can stand in for it.
    struct Actions: Sendable {
        var find: @Sendable () async throws -> ToolPackage = { try await ToolPackage.tried() }
        var download: @Sendable (ToolPackage, URL, @escaping @Sendable (Double) -> Void) async throws -> Void = { try await $0.download(to: $1, progress: $2) }
        var check: @Sendable (ToolPackage, URL) async throws -> Void = { try await $0.check($1) }
        var install: @Sendable (ToolPackage, URL) async throws -> Void = { try await $0.install($1) }
        var start: @Sendable () async throws -> Void = { try await ContainerTool.start() }
    }

    public convenience init() { self.init(Actions()) }
    init(_ actions: Actions) { self.actions = actions }

    /// For pictures, which show it in one moment of its work.
    public convenience init(showing step: Step) {
        self.init()
        self.step = step
    }

    /// `done` runs when the tool is there, also when its service did not
    /// start.
    public func install(done: @escaping @MainActor () -> Void) {
        guard work == nil else { return }
        problem = nil
        step = lacksOnlyService ? .start : .download(0)
        work = Task {
            do { try await run(done) } catch is CancellationError {} catch let error as URLError where error.code == .cancelled {} catch {
                problem = (error as? EngineService.Problem)?.sentence ?? error.localizedDescription
            }
            (step, work) = (nil, nil)
        }
    }

    /// While macOS installs the tool, nobody can stop it.
    public var canCancel: Bool {
        switch step {
        case .download, .start: true
        case .check, .install, nil: false
        }
    }

    public func cancel() { if canCancel { work?.cancel() } }

    private func run(_ done: @MainActor () -> Void) async throws {
        if !lacksOnlyService { try await bring() }
        lacksOnlyService = true
        done()
        step = .start
        try await actions.start()
        lacksOnlyService = false
    }

    private func bring() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "container-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "container.pkg")
        let package = try await actions.find()
        try await actions.download(package, file) { part in
            Task { @MainActor in if case .download = self.step { self.step = .download(part) } }
        }
        try Task.checkCancellation()
        step = .check
        try await actions.check(package, file)
        step = .install
        try await actions.install(package, file)
    }
}

/// An installer among Apple's releases.
struct ToolPackage: Equatable, Sendable {
    var url: URL
    var sha256: String

    /// Apple's team for this tool. macOS vouches for who has the certificate.
    private static let signer = "(UPBK2H6LZM)"
    private static let release = URL(string: "https://api.github.com/repos/apple/container/releases/tags/\(AppleTool.version)")!

    /// Of the version that Runnerlet was tried with. A newer one could answer in
    /// another way.
    static func tried() async throws -> ToolPackage {
        let (data, answer) = try await URLSession.shared.data(from: release)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw EngineService.Problem(sentence: "GitHub does not say where the installer is. Try again later.") }
        return try from(data)
    }

    /// Reads the answer of GitHub about a release.
    static func from(_ answer: Data) throws -> ToolPackage {
        struct Release: Decodable {
            struct Asset: Decodable {
                var name: String
                var digest: String?
                var browser_download_url: URL
            }
            var assets: [Asset]
        }
        let assets = (try? JSONDecoder().decode(Release.self, from: answer))?.assets ?? []
        guard let asset = assets.first(where: { $0.name.hasSuffix("-installer-signed.pkg") }),
              asset.browser_download_url.absoluteString.hasPrefix("https://github.com/apple/container/releases/download/"),
              let digest = asset.digest, digest.wholeMatch(of: /sha256:[0-9a-f]{64}/) != nil
        else { throw EngineService.Problem(sentence: "The release has no installer that this app knows.") }
        return ToolPackage(url: asset.browser_download_url, sha256: String(digest.dropFirst(7)))
    }

    func download(to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let watcher = DownloadWatcher(progress)
        let (part, answer) = try await URLSession.shared.download(from: url, delegate: watcher)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: part)
            throw EngineService.Problem(sentence: "GitHub did not send the installer. Try again later.")
        }
        try FileManager.default.moveItem(at: part, to: file)
    }

    /// Whether the file came whole, and whether it is from Apple.
    func check(_ file: URL) async throws {
        guard try await Self.sha256(of: file) == sha256 else { throw EngineService.Problem(sentence: "The download is damaged. Try again.") }
        let signature = await Shell.run("/usr/sbin/pkgutil", "--check-signature", file.path)
        guard signature.status == 0, Self.isFromApple(signature.output) else {
            throw EngineService.Problem(sentence: "The installer is not signed by Apple, so the app did not run it.")
        }
    }

    /// Reads what `pkgutil` says about a signature. The first certificate is
    /// the one that signed the file.
    static func isFromApple(_ words: String) -> Bool {
        let lines = words.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.contains("Notarization: trusted by the Apple notary service"), let first = lines.first(where: { $0.hasPrefix("1. ") }) else { return false }
        return first.hasPrefix("1. Developer ID Installer: ") && first.hasSuffix(signer)
    }

    @concurrent static func sha256(of file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty { hash.update(data: piece) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Runs the installer as root, after macOS asked for the password.
    func install(_ file: URL) async throws {
        let ask = "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges"
        let answer = await Shell.run(
            "/usr/bin/osascript", "-e", "on run argv", "-e", ask, "-e", "end run",
            script(for: file), "Runnerlet wants to install Apple’s container tool.")
        guard answer.status != 0 else { return }
        // The user closed the window with the password.
        if answer.output.contains("(-128)") { throw CancellationError() }
        throw EngineService.Problem(sentence: "The installer did not finish. \(answer.lastLine)")
    }

    /// Between the check and the password, another app could swap the file. So
    /// root takes a copy that nobody else can reach, and checks that one.
    func script(for file: URL, installer: String = "/usr/sbin/installer", safePlace: String = "/var/root") -> String {
        """
        set -e
        folder=$(/usr/bin/mktemp -d '\(safePlace)/container.XXXXXX')
        trap '/bin/rm -rf "$folder"' EXIT
        /bin/cp '\(file.path)' "$folder/container.pkg"
        if [ "$(/usr/bin/shasum -a 256 "$folder/container.pkg" | /usr/bin/cut -c 1-64)" != '\(sha256)' ]; then
            echo 'The file changed after the check.' >&2
            exit 1
        fi
        '\(installer)' -pkg "$folder/container.pkg" -target /
        """
    }
}

/// Tells how much of a download is there, once for each percent.
private final class DownloadWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?
    private var last = 0

    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [weak self] now, _ in
            let percent = Int(now.fractionCompleted * 100)
            guard let self, percent > last else { return }
            last = percent
            progress(Double(percent) / 100)
        }
    }
}

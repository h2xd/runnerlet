import CryptoKit
import Foundation
import RunnerWire
import Synchronization
import Testing
@testable import RunnerKit

@Suite struct AppUpdateTests {
    @Test func numbersCompareAsNumbers() {
        #expect(AppVersion.isOlder("0.9.0", than: "0.10.0") && AppVersion.isOlder("0.1.0-12252215", than: "0.2.0"))
        #expect(!AppVersion.isOlder("0.2.0", than: "0.2.0") && !AppVersion.isOlder("0.2.0-12252215", than: "0.2.0") && !AppVersion.isOlder("1.0.0", than: "0.2.0"))
        // What another Mac or GitHub says is free text.
        for words in ["", "dev", "0.2", "0.2.0.1", "v0.2.0", "0.2.0 now", "0.2.0/../x", "99999.0.0"] {
            #expect(AppVersion(words) == nil && !AppVersion.isOlder(words, than: "9.0.0") && !AppVersion.isOlder("0.1.0", than: words))
        }
    }

    @Test func theAddressesComeFromTheTagAlone() throws {
        let update = try AppUpdate.from(Data(#"{"tag_name":"v0.2.0","assets":[{"browser_download_url":"https://example.com/x"}]}"#.utf8))
        #expect(update.version == "0.2.0" && update.file.absoluteString == "https://github.com/h2xd/runnerlet/releases/download/v0.2.0/Runnerlet.dmg")
        #expect(update.seal.absoluteString == "https://github.com/h2xd/runnerlet/releases/download/v0.2.0/Runnerlet.dmg.signature")
        for answer in ["[]", "{}", #"{"tag_name":"0.2.0"}"#, #"{"tag_name":"v0.2.0/../../x"}"#, #"{"tag_name":"v0.2.0-1"}"#] {
            #expect(throws: EngineService.Problem.self) { try AppUpdate.from(Data(answer.utf8)) }
        }
    }

    @Test func onlyTheRightKeyFitsTheRightFile() throws {
        let key = Curve25519.Signing.PrivateKey(), mine = key.publicKey.rawRepresentation.base64EncodedString()
        let seal = try UpdateSeal.make(sha256: "abc", key: key)
        #expect(UpdateSeal.fits(seal + "\n", sha256: "abc", key: mine))
        #expect(!UpdateSeal.fits(seal, sha256: "abd", key: mine) && !UpdateSeal.fits(seal, sha256: "abc") && !UpdateSeal.fits("", sha256: "abc", key: mine))
        let plain = try key.signature(for: Data("abc".utf8)).base64EncodedString()
        #expect(!UpdateSeal.fits(plain, sha256: "abc", key: mine))
        #expect(Data(base64Encoded: UpdateSeal.publicKey)?.count == 32)
    }

    @Test func knowsWhetherMacOSIsNewEnough() { #expect(AppUpdate.runs(on: "26.0") && !AppUpdate.runs(on: "99.1")) }
}

/// With a real disk image that has a tiny app in it.
@Suite(.timeLimit(.minutes(1))) struct AppUpdateCheckTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "update-\(UUID())", directoryHint: .isDirectory)
    private let key = Curve25519.Signing.PrivateKey()
    private var trusted: String { key.publicKey.rawRepresentation.base64EncodedString() }

    private func app(_ place: String, version: String, id: String = "test.runnerlet") async throws -> URL {
        let app = folder.appending(path: "\(place)/Runnerlet.app", directoryHint: .isDirectory)
        let programs = app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: programs.appending(path: "Runnerlet"))
        let facts = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Runnerlet", "LSMinimumSystemVersion": "26.0"]
        try PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        #expect(await Shell.run("/usr/bin/codesign", "--force", "--sign", "-", app.path).status == 0)
        return app
    }

    private func image(of place: String) async throws -> URL {
        let file = folder.appending(path: "\(place).dmg")
        let made = await Shell.run("/usr/bin/hdiutil", "create", "-quiet", "-fs", "HFS+", "-srcfolder", folder.appending(path: place).path, file.path)
        #expect(made.status == 0, "\(made.output)")
        try UpdateSeal.make(sha256: try await ToolPackage.sha256(of: file), key: key).write(to: AppUpdate.seal(of: file), atomically: true, encoding: .utf8)
        return file
    }

    private func check(_ file: URL, as version: String, over app: URL, key: String? = nil) async -> (sentence: String?, isOpen: Bool) {
        let disk = folder.appending(path: "disk-\(UUID())", directoryHint: .isDirectory)
        let update = AppUpdate(version: version, file: file, seal: file)
        var sentence: String?
        do { _ = try await update.check(file, disk: disk, replacing: app, key: key ?? trusted) } catch { sentence = (error as? EngineService.Problem)?.sentence ?? "\(error)" }
        let isOpen = await Shell.run("/usr/bin/hdiutil", "detach", "-quiet", "-force", disk.path).status == 0
        return (sentence, isOpen)
    }

    @Test func takesOnlyTheAppThatItWasPromised() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let mine = try await app("mine", version: "0.1.0")
        _ = try await app("new", version: "0.2.0")
        _ = try await app("other", version: "0.2.0", id: "somebody.else")
        let (new, other) = (try await image(of: "new"), try await image(of: "other"))
        #expect(await check(new, as: "0.2.0", over: mine) == (nil, true))
        // A signed file under the name of a newer release.
        #expect(await check(new, as: "0.3.0", over: mine).sentence == "The download is not Runnerlet 0.3.0, so the app did not install it.")
        #expect(await check(other, as: "0.2.0", over: mine).sentence == "The download is not Runnerlet 0.2.0, so the app did not install it.")
        // Nothing opens a file with the wrong signature.
        let wrong = (sentence: "The signature of the new version is wrong, so the app did not install it.", isOpen: false)
        #expect(await check(new, as: "0.2.0", over: mine, key: UpdateSeal.publicKey) == wrong)
        try FileManager.default.removeItem(at: AppUpdate.seal(of: new))
        #expect(await check(new, as: "0.2.0", over: mine) == wrong)
    }
}

@MainActor @Suite struct AppUpdaterTests {
    private final class Notes: Sendable {
        private let lines = Mutex<[String]>([])
        func add(_ line: String) { lines.withLock { $0.append(line) } }
        var all: [String] { lines.withLock { $0 } }
    }
    private let notes = Notes()
    private let app = URL(filePath: "/apps/Runnerlet.app")

    private func actions(newest: String = "0.2.0") -> AppUpdater.Actions {
        AppUpdater.Actions(
            find: { [notes] in notes.add("find"); return AppUpdate(version: newest, file: URL(filePath: "/x"), seal: URL(filePath: "/x")) },
            download: { [notes] _, file, progress in notes.add("download"); try Data().write(to: file); progress(0.5) },
            check: { [notes] _, _, disk, _ in notes.add("check"); return disk },
            install: { [notes] _, app in notes.add("install"); return app },
            eject: { [notes] _ in notes.add("eject") })
    }

    private func run(_ updater: AppUpdater, restart: @escaping @MainActor (URL) async throws -> Void = { _ in }) async throws {
        updater.install(over: "0.1.0") { [notes] in notes.add("restart"); try await restart($0) } leave: { [notes] in notes.add("leave") }
        for _ in 0..<400 where updater.step != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(updater.step == nil)
    }

    @Test func toLookInstallsNothing() async {
        let updater = AppUpdater(app: app, actions())
        #expect(await updater.look() == "0.2.0" && notes.all == ["find"] && updater.step == nil)
    }

    @Test func goesFromTheClickToTheNewApp() async throws {
        try await run(AppUpdater(app: app, actions()))
        #expect(notes.all == ["find", "download", "check", "install", "eject", "restart", "leave"])
    }

    @Test func installsNothingOlderAndNothingThatFailsTheCheck() async throws {
        let same = AppUpdater(app: app, actions(newest: "0.1.0"))
        try await run(same)
        #expect(notes.all == ["find"] && same.problem == "There is no newer version.")
        var actions = actions()
        actions.check = { _, _, _, _ in throw EngineService.Problem(sentence: "Wrong.") }
        let wrong = AppUpdater(app: app, actions)
        try await run(wrong)
        #expect(!notes.all.contains("install") && notes.all.last == "eject" && wrong.problem == "Wrong.")
    }

    /// The old app stays open, so somebody can read what is wrong.
    @Test func staysWhenTheNewAppDoesNotOpen() async throws {
        let updater = AppUpdater(app: app, actions())
        try await run(updater) { _ in throw CancellationError() }
        #expect(!notes.all.contains("leave") && updater.problem?.hasPrefix("The new version is installed") == true)
    }

    @Test func theDownloadCanBeCancelled() async throws {
        var actions = actions()
        actions.download = { _, _, _ in try await Task.sleep(for: .seconds(60)) }
        let updater = AppUpdater(app: app, actions)
        updater.install(over: "0.1.0") { _ in } leave: {}
        #expect(updater.canCancel)
        updater.cancel()
        for _ in 0..<400 where updater.step != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(updater.step == nil && updater.problem == nil && !notes.all.contains("install"))
    }

    @Test func aCopyForDevelopmentStaysAsItIs() async throws {
        try await run(AppUpdater(app: nil, actions()))
        #expect(notes.all.isEmpty)
    }
}

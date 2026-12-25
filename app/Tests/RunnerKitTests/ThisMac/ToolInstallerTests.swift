import Foundation
import Synchronization
import RunnerWire
import Testing
@testable import RunnerKit

@Suite struct ToolPackageTests {
    private let sha = String(repeating: "ab", count: 32)

    private func release(name: String = "container-1.8.0-installer-signed.pkg", from: String = "https://github.com/apple/container/releases/download/1.8.0/a.pkg", digest: String) -> Data {
        Data(#"{"tag_name":"1.8.0","assets":[{"name":"container-dSYM.zip","digest":null,"browser_download_url":"https://github.com/x"},{"name":"\#(name)","digest":"\#(digest)","browser_download_url":"\#(from)"}]}"#.utf8)
    }

    @Test func findsTheSignedInstaller() throws {
        let package = try ToolPackage.from(release(digest: "sha256:\(sha)"))
        #expect(package.url.lastPathComponent == "a.pkg" && package.sha256 == sha)
    }

    @Test func takesNothingElse() {
        let problem = EngineService.Problem(sentence: "The release has no installer that this app knows.")
        for answer in [
            release(name: "container-installer-unsigned.pkg", digest: "sha256:\(sha)"),
            release(from: "https://github.com/somebody/container/releases/download/1/a.pkg", digest: "sha256:\(sha)"),
            release(digest: "sha256:'; rm x"), release(digest: ""), Data("[]".utf8),
        ] {
            #expect(throws: problem) { try ToolPackage.from(answer) }
        }
    }

    @Test func knowsTheSignatureOfApple() {
        let good = """
            Package "c.pkg":
               Status: signed by a developer certificate issued by Apple for distribution
               Notarization: trusted by the Apple notary service
               Certificate Chain:
                1. Developer ID Installer: Apple Inc. - Containerization (UPBK2H6LZM)
                   Expires: 2030-06-04 16:44:29 +0000
                2. Developer ID Certification Authority
            """
        #expect(ToolPackage.isFromApple(good))
        #expect(!ToolPackage.isFromApple(good.replacing("(UPBK2H6LZM)", with: "(ABCDE12345)")))
        #expect(!ToolPackage.isFromApple(good.replacing("   Notarization: trusted by the Apple notary service\n", with: "")))
        #expect(!ToolPackage.isFromApple("Status: no signature"))
        // The name of a certificate is free text, its team is not.
        #expect(!ToolPackage.isFromApple(good.replacing("Apple Inc. - Containerization (UPBK2H6LZM)", with: "Apple (UPBK2H6LZM) Fans (ABCDE12345)")))
    }

    @Test func refusesADamagedFileAndOneWithoutASignature() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).pkg")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let sum = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(try await ToolPackage.sha256(of: file) == sum)
        await #expect(throws: EngineService.Problem(sentence: "The download is damaged. Try again.")) {
            try await ToolPackage(url: file, sha256: sha).check(file)
        }
        await #expect(throws: EngineService.Problem(sentence: "The installer is not signed by Apple, so the app did not run it.")) {
            try await ToolPackage(url: file, sha256: sum).check(file)
        }
    }

    /// The part that runs as root, here as this user and with another
    /// installer.
    @Test func rootInstallsOnlyTheFileThatWasChecked() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "it's root \(UUID())", directoryHint: .isDirectory)
        let safe = FileManager.default.temporaryDirectory.appending(path: "safe-\(UUID())", directoryHint: .isDirectory)
        for place in [folder, safe] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
        defer { for place in [folder, safe] { try? FileManager.default.removeItem(at: place) } }
        let (file, notes, installer) = (safe.appending(path: "a.pkg"), safe.appending(path: "notes"), safe.appending(path: "installer"))
        try Data("abc".utf8).write(to: file)
        try "#!/bin/sh\necho \"$1 $3 $4 $(cat \"$2\")\" > '\(notes.path)'\n".write(to: installer, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installer.path)

        let swapped = await Shell.run("/bin/sh", "-c", ToolPackage(url: file, sha256: sha).script(for: file, installer: installer.path, safePlace: safe.path))
        #expect(swapped.status == 1 && swapped.lastLine == "The file changed after the check.")
        #expect(!FileManager.default.fileExists(atPath: notes.path))

        let sum = try await ToolPackage.sha256(of: file)
        let fine = await Shell.run("/bin/sh", "-c", ToolPackage(url: file, sha256: sum).script(for: file, installer: installer.path, safePlace: safe.path))
        #expect(fine.status == 0)
        #expect(try String(contentsOf: notes, encoding: .utf8) == "-pkg -target / abc\n")
        // Nothing of the copies stays.
        #expect(try FileManager.default.contentsOfDirectory(atPath: safe.path).sorted() == ["a.pkg", "installer", "notes"])
    }
}

@Suite struct RosettaTests {
    @Test func turnsItOffOnlyWithoutSettingsOfTheUser() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "home-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appending(path: ".config/container/config.toml")
        try AppleTool.turnOffRosetta(home: home)
        #expect(try String(contentsOf: file, encoding: .utf8) == "[build]\nrosetta = false\n")
        try "[build]\ncpus = 2\n".write(to: file, atomically: true, encoding: .utf8)
        try AppleTool.turnOffRosetta(home: home)
        #expect(try String(contentsOf: file, encoding: .utf8) == "[build]\ncpus = 2\n")
    }
}

@MainActor @Suite struct ToolInstallerTests {
    private final class Notes: Sendable {
        private let lines = Mutex<[String]>([])
        func add(_ line: String) { lines.withLock { $0.append(line) } }
        var all: [String] { lines.withLock { $0 } }
    }

    private func actions(_ notes: Notes) -> ToolInstaller.Actions {
        ToolInstaller.Actions(
            find: { notes.add("find"); return ToolPackage(url: URL(filePath: "/x"), sha256: "") },
            download: { _, file, progress in notes.add("download"); try Data().write(to: file); progress(0.5) },
            check: { _, _ in notes.add("check") },
            install: { _, file in notes.add("install \(FileManager.default.fileExists(atPath: file.path))") },
            start: { notes.add("start") })
    }

    private func wait(for tool: ToolInstaller) async throws {
        for _ in 0..<400 where tool.step != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(tool.step == nil)
    }

    @Test func goesFromTheDownloadToTheService() async throws {
        let notes = Notes()
        let tool = ToolInstaller(actions(notes))
        tool.install { notes.add("done") }
        #expect(tool.step == .download(0))
        // A second click changes nothing.
        tool.install { notes.add("again") }
        try await wait(for: tool)
        #expect(notes.all == ["find", "download", "check", "install true", "done", "start"] && tool.problem == nil)
    }

    @Test func installsNothingThatFailsTheCheck() async throws {
        let notes = Notes()
        var actions = actions(notes)
        actions.check = { _, _ in throw EngineService.Problem(sentence: "Not from Apple.") }
        let tool = ToolInstaller(actions)
        tool.install { notes.add("done") }
        try await wait(for: tool)
        #expect(notes.all == ["find", "download"] && tool.problem == "Not from Apple.")
    }

    /// To close the window with the password is no failure.
    @Test func goesBackWhenTheUserCancels() async throws {
        let notes = Notes()
        var actions = actions(notes)
        actions.install = { _, _ in throw CancellationError() }
        let tool = ToolInstaller(actions)
        tool.install { notes.add("done") }
        try await wait(for: tool)
        #expect(!notes.all.contains("done") && tool.problem == nil)

        actions.download = { _, _, _ in try await Task.sleep(for: .seconds(60)) }
        let slow = ToolInstaller(actions)
        slow.install { notes.add("done") }
        slow.cancel()
        try await wait(for: slow)
        #expect(slow.problem == nil)
    }

    /// The tool is there, so the rest of the app has to know.
    @Test func saysWhenOnlyTheServiceDoesNotStart() async throws {
        let notes = Notes()
        var actions = actions(notes)
        actions.start = { throw EngineService.Problem(sentence: "No kernel.") }
        let tool = ToolInstaller(actions)
        tool.install { notes.add("done") }
        try await wait(for: tool)
        #expect(notes.all.last == "done" && tool.problem == "No kernel." && tool.lacksOnlyService)
        // So another try only starts it.
        tool.install {}
        #expect(tool.step == .start && tool.problem == nil)
        try await wait(for: tool)
        #expect(notes.all.filter { $0 == "download" }.count == 1)
    }

    /// The first start gets the Linux kernel, which can take long.
    @Test func theStartOfTheServiceCanBeCancelled() async throws {
        var actions = actions(Notes())
        actions.start = { try await Task.sleep(for: .seconds(60)) }
        let tool = ToolInstaller(actions)
        tool.install {}
        while tool.step != .start { try await Task.sleep(for: .milliseconds(5)) }
        #expect(tool.canCancel)
        tool.cancel()
        try await wait(for: tool)
        #expect(tool.problem == nil && tool.lacksOnlyService)
    }
}

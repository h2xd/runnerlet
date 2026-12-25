import Foundation
import Synchronization
import Testing

@testable import RunnerEngine

private let answers = Bundle.module.url(forResource: "Answers", withExtension: nil)!.path

/// A folder with a fake `container` script. The script sees its folder as $D
/// and the real answers of the tool as $A, and appends each call to $D/calls
/// as its arguments and the value of $JIT.
private struct Fake: Sendable {
    let folder = URL.temporaryDirectory.appending(path: "ghr-cli-\(UUID().uuidString)", directoryHint: .isDirectory)

    init(_ script: String?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A socket that another test opens can narrow the umask just now.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        if let script { try install(script) }
    }

    func install(_ script: String) throws {
        let text = "#!/bin/sh\nD='\(folder.path)'\nA='\(answers)'\necho \"$* JIT=$JIT\" >> \"$D/calls\"\n\(script)\n"
        let path = folder.appending(path: "container").path
        try Data(text.utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }

    var cli: ContainerCLI { ContainerCLI(folders: [folder.path], home: folder) }

    var calls: [String] { read("calls").split(separator: "\n").map(String.init) }

    func read(_ name: String) -> String { (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "" }

    func waitFor(_ name: String) async throws {
        while !read(name).hasSuffix("\n") { try await Task.sleep(for: .milliseconds(5)) }
    }
}

private let toolScript = #"""
    case "$1 $2" in
    "list --format") cat "$A/container-list-running.json" ;;
    "stats --format") cat "$A/container-stats-running.json" ;;
    "image list") cat "$A/container-image-list.json" ;;
    "image delete")
      if [ "$3" = "missing:latest" ]; then echo 'Error: failed to delete one or more images: ["missing:latest"]' >&2; exit 1; fi ;;
    "stop no-such-vm") echo 'Error: notFound: "container with ID no-such-vm not found"' >&2; exit 1 ;;
    "stop "*) echo "$2" ;;
    "run -d") case "$*" in *gone:1*) echo 'Error: notFound: "image gone:1 not found"' >&2; exit 1 ;; esac; echo "started" ;;
    "build --build-arg") echo "step 1/2"; echo "warning on stderr" >&2; echo "step 2/2" ;;
    "builder stop"|"system start") ;;
    *) echo "Error: internalError: boom" >&2; echo "more" >&2; exit 1 ;;
    esac
    """#

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

@Test func theAnswersOfTheToolAreRead() async throws {
    let cli = try Fake(toolScript).cli
    #expect(try await cli.list() == [VM(name: "ghr-shape", startedAt: date("2026-11-14T16:44:57Z"))])
    #expect(try await cli.usage() == [
        VMUsage(name: "ghr-shape", memUsedBytes: 1_957_888, memLimitBytes: 268_435_456, cpuTime: .microseconds(1910))
    ])
    #expect(try await cli.images() == [
        BuiltImage(
            tag: "alpine:latest", digest: "f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf",
            createdAt: date("2026-11-05T18:00:31Z"))
    ])
}

@Test func emptyListsAreEmpty() async throws {
    let cli = try Fake(#"case "$1" in list) cat "$A/container-list-empty.json" ;; stats) cat "$A/container-stats-empty.json" ;; esac"#).cli
    #expect(try await cli.list().isEmpty)
    #expect(try await cli.usage().isEmpty)
}

@Test func imagesOfOtherRegistriesKeepTheirName() async throws {
    let cli = try Fake(#"echo '[{"id":"a","configuration":{"name":"ghcr.io/o/library/x:1","creationDate":"2026-11-05T18:00:31Z"}}]'"#).cli
    #expect(try await cli.images().map(\.tag) == ["ghcr.io/o/library/x:1"])
}

@Test func commandsAreRunAsTheToolExpectsThem() async throws {
    let fake = try Fake(toolScript)
    let cli = fake.cli
    try await cli.deleteImage("gh-runner-image:2")
    try await cli.stop("gha-1-2-x")
    try await cli.run(VMSpec(name: "gha-1-2-x", image: "gha-runner:latest", memory: "3g", cpus: 4, jitConfig: "secret-jit-config"))
    let written = Mutex(Data())
    try await cli.build(
        BuildSpec(
            folder: URL(filePath: "/data/build"), tag: "gha-runner:latest", baseImage: "ubuntu:24.04", runnerVersion: "2.338.2",
            extraPackages: ["zstd", "jq"])
    ) { piece in written.withLock { $0.append(piece) } }
    try await cli.stopBuilder()
    try await cli.startService()

    #expect(String(decoding: written.withLock { $0 }, as: UTF8.self) == "step 1/2\nwarning on stderr\nstep 2/2\n")
    #expect(fake.calls == [
        "image delete gh-runner-image:2 JIT=",
        "stop gha-1-2-x JIT=",
        "run -d --rm --name gha-1-2-x --memory 3g --cpus 4 --shm-size 1G -e JIT gha-runner:latest JIT=secret-jit-config",
        "build --build-arg BASE_IMAGE=ubuntu:24.04 --build-arg RUNNER_VERSION=2.338.2 --build-arg EXTRA_APT=zstd jq "
            + "-t gha-runner:latest /data/build JIT=",
        "builder stop JIT=",
        "system start --enable-kernel-install JIT=",
    ])
    #expect(fake.read(".config/container/config.toml") == "[build]\nrosetta = false\n", "without it, a Mac without Rosetta hangs in a build")
}

@Test func failuresSayWhatTheToolSaid() async throws {
    let cli = try Fake(toolScript).cli
    await #expect(throws: ContainerError.notFound) { try await cli.stop("no-such-vm") }
    await #expect(throws: ContainerError.failed(#"failed to delete one or more images: ["missing:latest"]"#)) {
        try await cli.deleteImage("missing:latest")
    }
    await #expect(throws: ContainerError.failed("internalError: boom")) { _ = try await cli.output(["fail"]) }

    // Nothing is gone here, there is only no such image.
    await #expect(throws: ContainerError.failed(#"notFound: "image gone:1 not found""#)) {
        try await cli.run(VMSpec(name: "gha-1-2-x", image: "gone:1", memory: "3g", cpus: 4, jitConfig: "x"))
    }

    let silent = try Fake("exit 3").cli
    await #expect(throws: ContainerError.failed("container stop: exit status 3")) { try await silent.stop("x") }
    await #expect(throws: ContainerError.failed("container build t: exit status 3")) {
        try await silent.build(BuildSpec(folder: URL(filePath: "/x"), tag: "t", baseImage: "b", runnerVersion: "1", extraPackages: [])) { _ in }
    }
    let garbled = try Fake("echo nonsense").cli
    await #expect(throws: ContainerError.unreadable("container list")) { _ = try await garbled.list() }
}

@Test func aToolThatIsInstalledLaterIsFound() async throws {
    let fake = try Fake(nil)
    let cli = fake.cli
    await #expect(throws: ContainerError.notInstalled) { _ = try await cli.list() }
    try fake.install("echo '[]'")
    #expect(try await cli.list().isEmpty)
}

@Test func theInstallFolderIsSearchedLast() {
    #expect(ContainerCLI.usualFolders.last == "/usr/local/bin")
}

@Test func muchOutputOnBothPipesDoesNotHang() async throws {
    let script = "head -c 1000000 /dev/zero; head -c 1000000 /dev/zero >&2; echo done"
    let command = Command(executable: URL(filePath: "/bin/sh"), arguments: ["-c", script])
    let result = try await command.run()
    #expect(result.output.count == 1_000_005)
    #expect(result.errors.count == 1_000_000)
}

@Test(arguments: 1...20) func aProgramThatLeavesAPipeOpenDoesNotHangAndLosesNothing(_: Int) async throws {
    let command = Command(executable: URL(filePath: "/bin/sh"), arguments: ["-c", "sleep 25 & echo hi"], grace: .zero)
    let began = ContinuousClock.now
    #expect(try await command.run().output == Data("hi\n".utf8))
    #expect(ContinuousClock.now - began < .seconds(15))
}

@Test(arguments: ["", "trap '' TERM\n"])
func cancellingEndsTheProgramBeforeItReturns(trap: String) async throws {
    let fake = try Fake("\(trap)echo $$ > \"$D/pid\"\nexec sleep 30")
    let command = Command(executable: fake.folder.appending(path: "container"), arguments: [], grace: .milliseconds(200))
    let task = Task { try await command.run() }
    try await fake.waitFor("pid")
    task.cancel()
    await #expect(throws: Never.self) { _ = try await task.value }
    let pid = try #require(pid_t(fake.read("pid").trimmingCharacters(in: .newlines)))
    #expect(kill(pid, 0) == -1)
}

@Test func aToolThatHangsGivesUpAfterAWhile() async throws {
    var cli = try Fake("exec sleep 30").cli
    cli.readLimit = .milliseconds(200)
    let began = ContinuousClock.now
    await #expect(throws: ContainerError.failed("container list gave no answer in 0 seconds")) { _ = try await cli.list() }
    #expect(ContinuousClock.now - began < .seconds(8))
}

@Test func aCancelledBuildThrowsCancellation() async throws {
    let fake = try Fake("echo $$ > \"$D/pid\"\nexec sleep 30")
    let spec = BuildSpec(folder: fake.folder, tag: "t", baseImage: "b", runnerVersion: "1", extraPackages: [])
    let task = Task { try await fake.cli.build(spec) { _ in } }
    try await fake.waitFor("pid")
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

// MARK: Kill

/// `kill` behaves as `mode` says; `list` shows the VM ghr-shape until the file
/// "gone" is there.
private func killScript(_ mode: String) -> String {
    #"""
    case "$1" in
    kill)
      case "\#(mode)" in
      ok) touch "$D/gone" ;;
      stay) ;;
      hang) exec sleep 30 ;;
      fail) echo "Error: internalError: XPC timeout" >&2; exit 1 ;;
      notfound) echo "Error: notFound: \"container with ID $2 not found\"" >&2; exit 1 ;;
      esac ;;
    list) if [ -e "$D/gone" ]; then echo '[]'; else cat "$A/container-list-running.json"; fi ;;
    esac
    """#
}

private let runtime = "/usr/local/libexec/container/plugins/container-runtime-linux/bin/container-runtime-linux"

/// What `ps` printed for one VM, plus neighbours that must not match.
private let processes = """
        1 /sbin/launchd
    70755 \(runtime) start --root /Users/x/Library/Application Support/com.apple.container/containers/ghr-shape --uuid ghr-shape
    70756 \(runtime) start --root /Users/x/Library/Application Support/com.apple.container/containers/ghr-shape-2 --uuid ghr-shape-2
    70760 /bin/zsh -c echo --uuid ghr-shape
    70761 /System/Library/Frameworks/Virtualization.framework/XPCServices/com.apple.Virtualization.VirtualMachine

    """

private final class Signals: Sendable {
    let sent = Mutex<[pid_t]>([])
    var all: [pid_t] { sent.withLock { $0 } }
}

/// A tool whose `ps` and signals are made up, so no real process is touched.
private func killer(_ mode: String, signalKills: Bool = true, listing: String = processes) throws
    -> (fake: Fake, cli: ContainerCLI, signals: Signals)
{
    let fake = try Fake(killScript(mode))
    let signals = Signals()
    var cli = fake.cli
    let gone = fake.folder.appending(path: "gone").path
    cli.killing.processes = { Data(listing.utf8) }
    cli.killing.signal = { pid in
        signals.sent.withLock { $0.append(pid) }
        if signalKills && pid == 70755 { FileManager.default.createFile(atPath: gone, contents: nil) }
        return 0
    }
    // Only a hang and a VM that stays need short limits.
    if mode == "hang" { cli.killing.toolLimit = .milliseconds(300) }
    if mode == "stay" || !signalKills { cli.killing.goneLimit = .milliseconds(300) }
    cli.killing.poll = .milliseconds(20)
    return (fake, cli, signals)
}

@Test func aVMThatTheToolKillsGetsNoSignal() async throws {
    let (fake, cli, signals) = try killer("ok")
    try await cli.kill("ghr-shape")
    #expect(fake.calls == ["kill ghr-shape JIT=", "list --format json JIT="])
    #expect(signals.all.isEmpty)
}

@Test func killingAMissingVMSaysSo() async throws {
    let (_, cli, signals) = try killer("notfound")
    await #expect(throws: ContainerError.notFound) { try await cli.kill("ghr-shape") }
    #expect(signals.all.isEmpty)
}

@Test(arguments: ["hang", "fail", "stay"])
func aFrozenVMIsKilled(mode: String) async throws {
    let (_, cli, signals) = try killer(mode)
    try await cli.kill("ghr-shape")
    #expect(signals.all == [70755])
}

@Test func aVMThatStaysListedIsAnError() async throws {
    let (_, cli, signals) = try killer("fail", signalKills: false)
    let error = await #expect(throws: ContainerError.self) { try await cli.kill("ghr-shape") }
    #expect(error?.reason.contains("internalError: XPC timeout") == true)
    #expect(error?.reason.contains("still listed") == true)
    #expect(signals.all == [70755])
}

@Test func aVMWithoutProcessThatIsNotListedIsNotFound() async throws {
    let (fake, cli, _) = try killer("fail", listing: "1 /sbin/launchd\n")
    FileManager.default.createFile(atPath: fake.folder.appending(path: "gone").path, contents: nil)
    await #expect(throws: ContainerError.notFound) { try await cli.kill("ghr-shape") }
}

@Test(arguments: ["", "a b", "-x", "a/b", "*"])
func aBadNameNeverReachesTheTool(name: String) async throws {
    let (fake, cli, signals) = try killer("ok")
    await #expect(throws: ContainerError.self) { try await cli.kill(name) }
    #expect(fake.calls.isEmpty)
    #expect(signals.all.isEmpty)
}

@Test func onlyTheProcessOfExactlyThatVMMatches() {
    let listing = """
          101 \(runtime) start --root /x/gha-1-100 --uuid gha-1-100
          102 \(runtime) start --root /x/gha-1-10 --uuid gha-1-10
          103 \(runtime) start --root /x/xgha-1-10 --uuid xgha-1-10
          104 /usr/bin/tail -f /tmp/log --uuid gha-1-10
          105 \(runtime) start --uuid gha-1-10 --root /x
        garbage line
        """
    for (name, pids) in [("gha-1-10", [102]), ("gha-1-100", [101]), ("gha-1-1", []), ("gha-1", [])] as [(String, [pid_t])] {
        #expect(ContainerCLI.hostProcesses(of: name, in: listing) == pids)
    }
}

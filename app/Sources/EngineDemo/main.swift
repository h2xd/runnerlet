import Foundation
import RunnerWire

@testable import EngineFakes
@testable import RunnerEngine

// The engine as it is, with a made-up GitHub, made-up VMs and two weeks of
// made-up history:
//
//     swift run EngineDemo [scene] [folder]
//
// It prints how to open the app with it. Nothing outside of the folder
// changes.

guard let scene = Scene(rawValue: CommandLine.arguments.dropFirst().first ?? Scene.live.rawValue) else {
    print("usage: EngineDemo [scene] [new folder]\n\nscenes:")
    for scene in Scene.allCases { print("  \(scene.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0))\(scene.about)") }
    exit(1)
}
// The path of a socket has little room, so the folder has a short one.
let paths = EnginePaths(data: URL(filePath: CommandLine.arguments.dropFirst(2).first ?? "/tmp/ghr-demo-\(getpid())", directoryHint: .isDirectory))
guard !FileManager.default.fileExists(atPath: paths.database.path) else {
    print("The folder \(paths.data.path) has data already.")
    exit(1)
}
try paths.createFolder()

let store = try Store(path: paths.database.path)
let containers = DemoContainers(scene)
let github = DemoGitHub(scene, store)
let vault = FakeVault()
// As long as a quick user needs to say yes to macOS.
vault.hooks[.ask] = { try await Task.sleep(for: .seconds(1)) }
// Not the keys of this user: whoever is in that file can log in.
let door = FakeRemoteLogin(address: "ann@mac-mini.local")
let guests = Guests(book: GuestBook(file: paths.data.appending(path: "ssh/authorized_keys"), paths: paths), door: door, name: "Mac mini")
var seed = Seed(scene, store, vault, github, containers)
try seed.plant()
if [.new, .empty].contains(scene) {
    door.turn(on: false)
} else {
    let guest = UUID()
    try guests.book.invite(guest, key: FakeRemoteLogin.key, until: .now + 60, at: .now)
    try guests.book.welcome(guest, key: FakeRemoteLogin.key, name: "MacBook Pro", at: .now)
}
let version = (try? String(contentsOfFile: "VERSION", encoding: .utf8))?.trimmingCharacters(in: .newlines)
let engine = Engine(
    paths: paths, store: store, vault: vault, version: version ?? "dev", machine: MachineInfo(name: "Mac mini", cores: 10, memoryBytes: 16 << 30),
    github: github, containers: containers, mac: DemoMac(containers), notifier: DemoNotifier(), guests: guests)
print("Runnerlet -engineSocket \(paths.socket)")

if scene == .live {
    let driver = Driver(store: store, github: github, containers: containers)
    Task { await driver.run() }
}
// Ctrl-C ends it at once. The jobs are made up, so nobody waits for them.
try await engine.run(until: AsyncStream { _ in })

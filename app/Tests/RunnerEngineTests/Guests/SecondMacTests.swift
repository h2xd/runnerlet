import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine
@testable import RunnerKit

/// The ssh server of macOS on a port of its own, for this user, with a list of
/// keys in a folder of the test. The real one and `~/.ssh` stay as they are.
private final class OwnRemoteLogin: RemoteLogin {
    let address: String
    private let key: SSHKey
    private let server = Process()

    init(keys: URL, in folder: URL) async throws {
        let host = folder.appending(path: "host")
        let made = try await Command(executable: URL(filePath: "/usr/bin/ssh-keygen"), arguments: ["-q", "-t", "ed25519", "-N", "", "-f", host.path]).run()
        try #require(made.succeeded)
        key = try #require(SSHKey(try String(contentsOf: host.appendingPathExtension("pub"), encoding: .utf8)))
        let port = try Self.freePort()
        address = "ssh://\(NSUserName())@127.0.0.1:\(port)"
        let config = folder.appending(path: "sshd_config")
        try """
            Port \(port)
            ListenAddress 127.0.0.1
            HostKey \(host.path)
            AuthorizedKeysFile "\(keys.path.replacing("\"", with: "\\\""))"
            StrictModes no
            UsePAM no
            PidFile none
            PasswordAuthentication no
            KbdInteractiveAuthentication no
            """.write(to: config, atomically: true, encoding: .utf8)
        server.executableURL = URL(filePath: "/usr/sbin/sshd")
        server.arguments = ["-D", "-e", "-f", config.path]
        server.standardError = try FileHandle(forWritingTo: Self.empty(folder.appending(path: "sshd.log")))
        try server.run()
        try await eventually("sshd listens") { Self.connects(to: port) }
    }

    deinit { server.terminate() }

    func isOn() async -> Bool { true }
    func hostKey() async throws -> SSHKey { key }

    private static func empty(_ file: URL) throws -> URL {
        try Data().write(to: file)
        return file
    }

    private static func freePort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = local(0)
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        try withUnsafeMutablePointer(to: &address) {
            try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                try #require(bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0)
            }
        }
        return UInt16(bigEndian: address.sin_port)
    }

    private static func connects(to port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = local(port)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    private static func local(_ port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return address
    }
}

/// From the invitation to the end of the watching, with the real ssh, the real
/// sshd and the real program `gh-runner`.
@Suite struct SecondMacTests {
    /// What the ssh of a guest gets when it asks for something of its own.
    private func ask(_ command: String, _ machine: Machine, keys: URL) async -> Shell.Result {
        let options = WatchKey(for: machine.id, in: keys).options()
        return await Shell.run("/usr/bin/ssh", ["-T", "-o", "BatchMode=yes"] + options + ["--", machine.route.host ?? "", command])
    }

    @Test(.timeLimit(.minutes(1))) @MainActor func anInvitationLetsAnotherMacWatch() async throws {
        // The keys of sshd have to be known before the engine is there.
        let outside = try TemporaryFolder()
        let hard = "Ann’s \"own\" it's"
        let keysFile = outside.url.appending(path: "keys")
        let door = try await OwnRemoteLogin(keys: keysFile, in: outside.url)
        let engine = try RunningEngine(clock: FakeClock(.now), subfolder: hard, door: door)
        // sshd reads the file of the engine through a link of a fixed name.
        try FileManager.default.createSymbolicLink(at: keysFile, withDestinationURL: engine.paths.data.appending(path: "ssh/authorized_keys"))
        let program = Bundle(for: TemporaryFolder.self).bundleURL.deletingLastPathComponent().appending(path: "gh-runner")
        try FileManager.default.createDirectory(at: engine.paths.link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: engine.paths.link, withDestinationURL: program)
        try await eventually("the sockets are there") { engine.hasSockets }

        let here = MachineLink(Machine(route: .thisMac), enginePath: engine.paths.socket)
        here.start()
        defer { here.stop() }
        try await eventually { here.isOnline }
        let file = outside.url.appending(path: "Runner Mac.runnerlet")
        try await here.ask(.invite).write(to: file)

        // The other Mac.
        let keys = outside.url.appending(path: "Other Mac")
        let invitation = try Invitation(file: file)
        let machine = try await invitation.accept(as: "Ann’s Laptop", keys: keys)
        #expect(machine.route == .invited(door.address) && machine.nickname == "Runner Mac" && machine.id == invitation.id)
        #expect(try await here.ask(.guests).guests == [.init(id: invitation.id, name: "Ann’s Laptop")])
        #expect(try FileManager.default.contentsOfDirectory(atPath: keys.appending(path: machine.id.uuidString).path).sorted() == ["key", "known_hosts"])

        let options = WatchKey(for: machine.id, in: keys).options()
        let there = MachineLink(machine) { [address = door.address] () throws(LinkFailure) in try .ssh(host: address, options: options) }
        there.start()
        defer { there.stop() }
        try await eventually("the other Mac watches") { there.isOnline }
        #expect(there.snapshot?.machine.name == "Runner Mac")
        #expect(try await there.ask(.jobs(JobQuery())).jobs.isEmpty)
        await #expect(throws: RequestError.refused("Another Mac can only watch and stop jobs. Change this on the runner Mac.", nil)) {
            _ = try await there.ask(.invite)
        }

        // The key opens nothing else.
        let shell = await ask("echo inside", machine, keys: keys)
        #expect(!shell.output.contains("inside"))
        let forward = await Shell.run(
            "/usr/bin/ssh", ["-T", "-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-W", "127.0.0.1:22"] + options + ["--", door.address])
        #expect(forward.status != 0 && forward.output.contains("prohibited"), "\(forward.output)")

        // Used once is used up.
        await #expect(throws: Invitation.Problem(sentence: "This invitation was used already, or it is too old. Make a new one on Runner Mac.")) {
            try await invitation.accept(as: "Stranger", keys: outside.url.appending(path: "Third Mac"))
        }

        #expect(try await here.ask(.removeGuest(machine.id)).message == "Ann’s Laptop may not watch any more.")
        try await eventually("the other Mac is out") {
            there.retryNow()
            return there.failure == .loginRefused
        }
        #expect(try String(contentsOf: keysFile, encoding: .utf8) == "")
    }
}

import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

private let hostKey = SSHKey("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI" + String(repeating: "F", count: 43))!

private func invitation(address: String = "ann@mini.local", name: String = "Mac mini", until end: Date = .distantFuture) -> Invitation {
    Invitation(id: UUID(), name: name, address: address, hostKey: hostKey, key: "-----BEGIN OPENSSH PRIVATE KEY-----\nx\n", expiresAt: end)
}

@Suite struct InvitationTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "invitation-tests-\(UUID())", directoryHint: .isDirectory)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    private func file(_ text: String) throws -> URL {
        let file = folder.appending(path: "x.runnerlet")
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    @Test func goesOverAsAFileThatOnlyTheUserCanRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let sent = invitation(until: Date(timeIntervalSince1970: 1_800_000_000))
        let file = folder.appending(path: sent.fileName)
        try sent.write(to: file)
        #expect(file.lastPathComponent == "Mac mini.runnerlet")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try Invitation(file: file) == sent)
        #expect(invitation(name: "A/B: C").fileName == "A-B- C.runnerlet")
    }

    /// The file is from outside, and its address becomes a word for ssh.
    @Test(arguments: ["-oProxyCommand=touch /tmp/x", "", "a b", "mini\nHost *"])
    func anAddressThatIsNoneIsRefused(address: String) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "x.runnerlet")
        try invitation(address: address).write(to: file)
        #expect(throws: Invitation.Problem(sentence: "This file is not an invitation, or a newer version of Runnerlet made it.")) { try Invitation(file: file) }
    }

    @Test func otherFilesAreRefused() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = String(decoding: try JSONEncoder.engine.encode(invitation()), as: UTF8.self)
        for text in ["", "{}", good.replacing("BEGIN OPENSSH", with: "BEGIN"), good.replacing("Mac mini", with: ""), good.replacing("ssh-ed25519", with: "ssh-rsa")] {
            #expect(throws: Invitation.Problem.self, "\(text)") { try Invitation(file: try file(text)) }
        }
        #expect(throws: Invitation.Problem.self) { try Invitation(file: folder.appending(path: "none.runnerlet")) }
        #expect(try Invitation(file: try file(good.replacing("Mac mini", with: "Mac\\u0007" + String(repeating: "x", count: 99)))).name == "Mac" + String(repeating: "x", count: 57))
    }

    @Test func anOldOneIsNotTried() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let late = invitation(until: Date(timeIntervalSince1970: 1000))
        await #expect(throws: Invitation.Problem(sentence: "This invitation is too old. Make a new one on Mac mini.")) {
            try await late.accept(at: Date(timeIntervalSince1970: 1000), keys: folder)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
    }

    /// Nobody listens on the port, so the key would be of no use.
    @Test func aMacOutOfReachLeavesNothingBehind() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let off = invitation(address: "ssh://ann@127.0.0.1:1")
        await #expect(throws: Invitation.Problem(
            sentence: "Remote Login is off. On “127.0.0.1:1”, turn on Remote Login in System Settings, under General and Sharing.")) {
            try await off.accept(as: "Laptop", keys: folder)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
    }

    @Test func knowsItsOwnMac() {
        #expect(!invitation(address: "ann@surely-another-mac.local").isFromThisMac)
        #expect(!invitation(address: "ann").isFromThisMac)
    }

    /// The config and the other keys of the user stay out of it.
    @Test func sshUsesOnlyTheKeyOfThatMac() {
        let id = UUID()
        let options = WatchKey(for: id, in: URL(filePath: "/Users/a%b/My Macs")).options()
        let folder = "/Users/a%%b/My Macs/\(id)"
        #expect(options == [
            "-F", "none", "-i", "\(folder)/key", "-o", "IdentitiesOnly=yes", "-o", "HostKeyAlias=runnerlet-\(id)",
            "-o", "UserKnownHostsFile=\"\(folder)/known_hosts\"", "-o", "StrictHostKeyChecking=yes",
        ])
        let arguments = LineConnection.sshArguments(host: "mini", options)
        #expect(arguments.firstIndex(of: "--")! > arguments.lastIndex(of: "StrictHostKeyChecking=yes")!)
    }

    @Test func anInvitedMacNeedsNoCommand() {
        let route = Machine.Route.invited("ann@mini.local")
        #expect(LinkFailure.loginRefused.hint(for: route) == "“mini.local” does not let this Mac watch any more. Make a new invitation there.")
        #expect(LinkFailure.loginRefused.fix(for: route) == nil && LinkFailure.unknownHostKey.fix(for: route) == nil)
        #expect(LinkFailure.loginRefused.hint(for: .ssh("ann@mini")).hasSuffix("type the password of “ann@mini”."))
    }

    @Test func aNewInvitationTakesThePlaceOfTheOldOne() throws {
        var settings = AppSettings()
        let (mine, old) = (Machine(route: .thisMac), Machine(route: .ssh("ann@Mini.local"), nickname: "Attic", inMenuBar: false))
        settings.machines = [old, mine]
        settings.widgets = [RepoWidget(.init(machine: old.id, repo: 3)), RepoWidget(.init(machine: mine.id, repo: 3))]
        let new = Machine(route: .invited("ann@mini.local"), nickname: "Mac mini")
        #expect(settings.watch(new) == old.id)
        #expect(settings.machines == [Machine(id: new.id, route: new.route, nickname: "Attic", inMenuBar: false), mine])
        #expect(settings.widgets.map(\.id.machine) == [new.id, mine.id])
        let other = Machine(route: .invited("ann@studio.local"), nickname: "Studio")
        #expect(settings.watch(other) == nil)
        #expect(settings.machines.last == other && settings.machines.count == 3)
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}

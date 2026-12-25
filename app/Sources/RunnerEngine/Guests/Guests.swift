import Foundation
import RunnerWire

/// Lets other Macs watch this one.
struct Guests: Sendable {
    private static let invitationLasts: Duration = .hours(1)

    let book: GuestBook
    let door: any RemoteLogin
    /// Of this Mac.
    let name: String

    func list(at now: Date) async throws -> GuestList {
        GuestList(guests: try book.guests(at: now), isRemoteLoginOn: await door.isOn())
    }

    func invite(at now: Date) async throws -> Invitation {
        let hostKey = try await door.hostKey()
        let (secret, key) = try await Self.newKey()
        let invitation = Invitation(id: UUID(), name: name, address: door.address, hostKey: hostKey, key: secret, expiresAt: now + Self.invitationLasts)
        try book.invite(invitation.id, key: key, until: invitation.expiresAt, at: now)
        return invitation
    }

    private static func newKey() async throws -> (secret: String, key: SSHKey) {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "invitation-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let file = folder.appending(path: "key")
        let made = try await Command(executable: URL(filePath: "/usr/bin/ssh-keygen"), arguments: ["-q", "-t", "ed25519", "-N", "", "-C", "", "-f", file.path]).run()
        guard made.succeeded, let key = SSHKey(try String(contentsOf: file.appendingPathExtension("pub"), encoding: .utf8)) else {
            throw Invalid("ssh-keygen did not make a key.")
        }
        return (try String(contentsOf: file, encoding: .utf8), key)
    }

    /// The guest is at the other end of `input`: its key on the first line and
    /// the name of its Mac on the second one.
    static func welcome(_ id: UUID, into book: GuestBook, from input: FileHandle, at now: Date) throws {
        var said = Data()
        while said.count < 4096, said.count(where: { $0 == UInt8(ascii: "\n") }) < 2, let piece = try input.read(upToCount: 1), !piece.isEmpty { said += piece }
        let lines = String(decoding: said, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let key = lines.first.flatMap(SSHKey.init) else { throw Invalid("The other Mac sent no key.") }
        try book.welcome(id, key: key, name: lines.dropFirst().first ?? "", at: now)
    }
}

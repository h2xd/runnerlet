import Foundation
import RunnerWire

/// The key with which this Mac watches one other Mac. It is made here and
/// never leaves this Mac. The other one lets it watch, and nothing else.
public struct WatchKey: Sendable {
    /// Not in the folder of the engine, which goes to the Trash when the user
    /// starts fresh.
    public static let all = URL.applicationSupportDirectory.appending(path: "Runnerlet/Macs", directoryHint: .isDirectory)

    let folder: URL
    /// The name under which `knownHosts` has the other Mac, whatever its
    /// address is.
    private let alias: String

    var file: URL { folder.appending(path: "key") }
    private var knownHosts: URL { folder.appending(path: "known_hosts") }

    public init(for machine: Machine.ID, in all: URL = Self.all) {
        (folder, alias) = (all.appending(path: machine.uuidString, directoryHint: .isDirectory), "runnerlet-\(machine)")
    }

    /// Makes the key and returns its public part.
    func make(trusting host: SSHKey) async throws -> SSHKey {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try "\(alias) \(host.text)\n".write(to: knownHosts, atomically: true, encoding: .utf8)
        let made = await Shell.run("/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "", "-f", file.path)
        let half = file.appendingPathExtension("pub")
        guard made.status == 0, let key = SSHKey(try String(contentsOf: half, encoding: .utf8)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try files.removeItem(at: half)
        return key
    }

    /// Deletes the key. The other Mac still has the line that lets it in, but
    /// nobody has the key for it any more.
    public func forget() { try? FileManager.default.removeItem(at: folder) }

    /// What ssh needs to use this key and to be sure of the other Mac. The own
    /// config of the user stays out of it.
    func options(with key: URL? = nil) -> [String] {
        ["-F", "none", "-i", (key ?? file).path.replacing("%", with: "%%"), "-o", "IdentitiesOnly=yes", "-o", "HostKeyAlias=\(alias)",
         "-o", "UserKnownHostsFile=\"\(knownHosts.path.replacing("%", with: "%%"))\"", "-o", "StrictHostKeyChecking=yes"]
    }
}

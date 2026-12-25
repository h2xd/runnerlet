import Foundation
import RunnerWire
import SystemConfiguration

/// The ssh server of this Mac, which the user turns on in System Settings.
protocol RemoteLogin: Sendable {
    /// Where another Mac finds this one.
    var address: String { get }
    func isOn() async -> Bool
    /// How another Mac knows that it talks to this one.
    func hostKey() async throws -> SSHKey
}

/// Of macOS.
struct SystemRemoteLogin: RemoteLogin {
    var address: String {
        let name = SCDynamicStoreCopyLocalHostName(nil).map { "\($0 as String).local" } ?? ProcessInfo.processInfo.hostName
        return "\(NSUserName())@\(name)"
    }

    func isOn() async -> Bool { (try? await hostKey()) != nil }

    /// macOS makes the key when somebody asks for it the first time.
    func hostKey() async throws -> SSHKey {
        let answer = try await Command(executable: URL(filePath: "/usr/bin/ssh-keyscan"), arguments: ["-T", "5", "-t", "ed25519", "127.0.0.1"]).run()
        for line in String(decoding: answer.output, as: UTF8.self).split(separator: "\n") {
            if let space = line.firstIndex(of: " "), let key = SSHKey(String(line[line.index(after: space)...])) { return key }
        }
        throw Invalid("Remote Login is off on this Mac. Turn it on in System Settings, under General and Sharing.")
    }
}

import Foundation
import RunnerWire

/// Why the app cannot reach an engine. Every case tells the user what to do.
public enum LinkFailure: Error, Equatable, Sendable {
    case engineStopped
    case notInstalled
    case unknownHost
    case unknownHostKey
    /// The other Mac was set up again, or it is not the one it was.
    case changedHostKey
    case loginRefused
    case connectionRefused
    case timedOut
    /// This Mac has no network.
    case noNetwork
    case otherVersion(theirs: Int)
    case lost(String)

    /// The numbers come from `gh-runner bridge`, the shell and ssh, in this
    /// order.
    init(sshStatus: Int32, complaint: String) {
        let says = { (words: String) in complaint.localizedCaseInsensitiveContains(words) }
        self = switch sshStatus {
        case engineGoneStatus: .engineStopped
        case 126, 127: .notInstalled
        case 255 where says("host identification has changed"): .changedHostKey
        case 255 where says("Host key verification failed"): .unknownHostKey
        // ssh offered all its keys, and the other Mac hung up.
        case 255 where says("Permission denied") || says("Too many authentication failures"): .loginRefused
        case 255 where says("Connection refused"): .connectionRefused
        // Only a Mac that is awake and near answers to such a name.
        case 255 where says("Could not resolve") && says(".local:"): .timedOut
        case 255 where says("Could not resolve"): .unknownHost
        case 255 where says("Network is unreachable") || says("Network is down"): .noNetwork
        case 255 where says("timed out") || says("No route to host"): .timedOut
        default: .lost(complaint.split(whereSeparator: \.isNewline).last.map(String.init) ?? "")
        }
    }

    public var title: String {
        switch self {
        case .engineStopped: "The runner is off"
        case .notInstalled: "Runnerlet is not installed there"
        case .unknownHost: "No Mac with this name"
        case .unknownHostKey: "This Mac does not know the other one yet"
        case .changedHostKey: "The other Mac shows a new key"
        case .loginRefused: "The login was refused"
        case .connectionRefused: "Remote Login is off"
        case .timedOut: "The Mac does not answer"
        case .noNetwork: "This Mac has no network"
        case .otherVersion: "The versions do not match"
        case .lost: "The connection was lost"
        }
    }

    public func hint(for route: Machine.Route) -> String {
        let address = route.host.map { "“\($0)”" } ?? "this Mac"
        // Without the user in front of it.
        let host = route.host.map { "“\($0.split(separator: "@").last.map(String.init) ?? $0)”" } ?? address
        return switch self {
        case .loginRefused where route.isInvited: "\(host) does not let this Mac watch any more. Make a new invitation there."
        case .unknownHostKey where route.isInvited, .changedHostKey where route.isInvited: "Another Mac answered, or \(host) was set up again. Make a new invitation there."
        case .engineStopped: "Start it in Runnerlet on \(host)."
        case .notInstalled: "Open Runnerlet once on \(host) and choose to run jobs there."
        case .unknownHost: "Check the name \(host). It can also be an address or a name from your SSH config."
        case .unknownHostKey: "Connect once in Terminal and confirm the key of \(host)."
        case .changedHostKey:
            "\(host) was set up again, or another computer answers in its place. When you know that it was set up again, forget the old key and connect once."
        case .loginRefused: "\(host) needs to know the key of this Mac. Run the command once and type the password of \(address)."
        case .connectionRefused: "On \(host), turn on Remote Login in System Settings, under General and Sharing."
        case .timedOut: "Check that \(host) is awake and on the same network, and that Runnerlet may use the local network in System Settings, under Privacy & Security."
        case .noNetwork: "Connect it to the network of \(host)."
        case .otherVersion(let theirs):
            theirs > engineProtocol ? "Update Runnerlet on this Mac." : "Update Runnerlet on \(host)."
        case .lost(let reason): "Trying again in a moment.\(reason.isEmpty ? "" : " The last message was “\(reason)”.")"
        }
    }

    /// The command that solves the problem, for a shell. A Mac without a key
    /// of its own makes one first.
    public func fix(for route: Machine.Route, hasKey: Bool = SSHConfig.hasKey()) -> String? {
        guard case .ssh(let host) = route else { return nil }
        func quoted(_ text: String) -> String { text.wholeMatch(of: /[A-Za-z0-9@._:%-]+/) == nil ? "'\(text.replacing("'", with: #"'\''"#))'" : text }
        let word = quoted(host)
        return switch self {
        case .changedHostKey: "ssh-keygen -R \(quoted(host.split(separator: "@").last.map(String.init) ?? host)) && ssh \(word) exit"
        case .unknownHostKey: "ssh \(word) exit"
        case .loginRefused: (hasKey ? "" : "ssh-keygen -t ed25519 && ") + "ssh-copy-id \(word)"
        default: nil
        }
    }
}

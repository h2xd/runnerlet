import Foundation
import RunnerWire
import SystemConfiguration

extension Invitation {
    /// Why a file does not let this Mac watch another one.
    public struct Problem: Error, Equatable {
        public var sentence: String
    }

    /// Reads the file that came over. It is from outside, so nothing in it is
    /// taken as it is.
    public init(file: URL) throws(Problem) {
        guard let data = Data(opened: file) else {
            throw Problem(sentence: "The file cannot be opened. Look for it in your Downloads folder and open it from there.")
        }
        guard let read = try? JSONDecoder.engine.decode(Invitation.self, from: data), LineConnection.isValidHost(read.address),
              !read.name.isEmpty, read.key.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----")
        else { throw Problem(sentence: "This file is not an invitation, or a newer version of Runnerlet made it.") }
        self = read
        name = String(name.components(separatedBy: .controlCharacters).joined().prefix(60))
    }

    /// The file that goes over to the other Mac.
    public func write(to file: URL) throws {
        let data = try JSONEncoder.engine.encode(self)
        // It has a key in it.
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// "Mac mini.runnerlet"
    public var fileName: String { name.replacing("/", with: "-").replacing(":", with: "-") + "." + Self.fileExtension }

    /// Whether the user opened it on the Mac that made it.
    public var isFromThisMac: Bool {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String? else { return false }
        return address.lowercased().hasSuffix("@\(name).local".lowercased())
    }

    /// Makes a key on this Mac and trades the one of the invitation for it.
    /// The result is the Mac that this one can watch from now on.
    public func accept(as myName: String = Self.thisMac, at now: Date = .now, keys: URL = WatchKey.all) async throws(Problem) -> Machine {
        guard now < expiresAt else { throw Problem(sentence: "This invitation is too old. Make a new one on \(name).") }
        let key = WatchKey(for: id, in: keys)
        do {
            // From an earlier try that did not get through.
            key.forget()
            let mine = try await key.make(trusting: hostKey)
            try await trade(for: mine, myName, key)
            return Machine(id: id, route: .invited(address), nickname: name)
        } catch {
            key.forget()
            throw error as? Problem ?? Problem(sentence: "This Mac could not make a key. \(error.localizedDescription)")
        }
    }

    private func trade(for mine: SSHKey, _ myName: String, _ key: WatchKey) async throws {
        let ticket = key.folder.appending(path: "ticket")
        guard FileManager.default.createFile(atPath: ticket.path, contents: Data(self.key.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: ticket) }
        let said = "\(mine.text)\n\(myName.components(separatedBy: .newlines).joined(separator: " "))\n"
        let answer = await Shell.run("/usr/bin/ssh", LineConnection.sshArguments(host: address, key.options(with: ticket)), input: said)
        if answer.output.split(whereSeparator: \.isNewline).contains(Substring(guestIsWelcome)) { return }
        switch LinkFailure(sshStatus: answer.status, complaint: answer.output) {
        case .loginRefused: throw Problem(sentence: "This invitation was used already, or it is too old. Make a new one on \(name).")
        case .unknownHostKey: throw Problem(sentence: "Another Mac answered at the address of \(name). Make a new invitation there.")
        case .lost(let reason) where answer.status != 255: throw Problem(sentence: reason.isEmpty ? "\(name) did not take the key of this Mac." : reason)
        case let failure: throw Problem(sentence: "\(failure.title). \(failure.hint(for: .invited(address)))")
        }
    }

    /// The name of this Mac, as in System Settings.
    public static var thisMac: String { SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ProcessInfo.processInfo.hostName }
}

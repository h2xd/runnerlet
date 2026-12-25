import Foundation
@testable import RunnerWire
import Testing

@testable import RunnerKit

private func strings(_ lines: [Data]) -> [String] { lines.map { String(decoding: $0, as: UTF8.self) } }

@Suite struct LineBufferTests {
    let limit = 16 << 20

    @Test func aLineOverSeveralChunks() throws {
        var buffer = LineBuffer(limit: limit)
        #expect(try buffer.append(Data("he".utf8)).isEmpty)
        #expect(try buffer.append(Data("ll".utf8)).isEmpty)
        #expect(strings(try buffer.append(Data("o\nwor".utf8))) == ["hello"])
        #expect(strings(try buffer.append(Data("ld\n".utf8))) == ["world"])
    }

    @Test func severalLinesInOneChunkAndNothingLeft() throws {
        var buffer = LineBuffer(limit: limit)
        #expect(strings(try buffer.append(Data("a\n\nbb\n".utf8))) == ["a", "", "bb"])
        #expect(strings(try buffer.append(Data("c\n".utf8))) == ["c"])
        #expect(try buffer.append(Data()).isEmpty)
    }

    @Test func aLineWithoutAnEndIsTooLongOnlyOverTheLimit() throws {
        var buffer = LineBuffer(limit: limit)
        #expect(try buffer.append(Data(count: limit)).isEmpty)
        #expect(throws: LineConnection.LineTooLong.self) { try buffer.append(Data(count: 1)) }
    }

    @Test func manyLinesLongerThanTheLimitTogetherAreFine() throws {
        var buffer = LineBuffer(limit: limit)
        var chunk = Data(count: limit / 2 + 1)
        chunk.append(UInt8(ascii: "\n"))
        #expect(try buffer.append(chunk + chunk).count == 2)
    }
}

@Suite struct SSHTests {
    @Test func sshNeverAsksAndCannotReadTheHostAsAnOption() throws {
        let arguments = LineConnection.sshArguments(host: "me@mini.local")
        let end = try #require(arguments.firstIndex(of: "--"))
        #expect(Array(arguments[(end + 1)...]) == ["me@mini.local", LineConnection.remoteEngine])
        let options = arguments[..<end]
        #expect(options.contains("BatchMode=yes"))
        #expect(options.contains("-T"))
        #expect(options.contains("ConnectTimeout=10"))
        #expect(options.contains("ServerAliveInterval=15"))
        // The path has a space and needs the home of the other Mac.
        #expect(LineConnection.remoteEngine.hasPrefix(#""$HOME/"#))
        #expect(LineConnection.remoteEngine.hasSuffix(#"gh-runner" bridge"#))
    }

    @Test(arguments: ["mini", "mini.local", "me@10.0.0.2", "fe80::1%en0"])
    func goodHosts(host: String) { #expect(LineConnection.isValidHost(host)) }

    @Test(arguments: ["", "-oProxyCommand=x", "-", "a b", "a\tb", "a\nb", " mini", "mini\r"])
    func badHosts(host: String) {
        #expect(!LineConnection.isValidHost(host))
        #expect(throws: LinkFailure.unknownHost) { try LineConnection.ssh(host: host) }
    }

    @Test(arguments: [
        (Int32(255), "Host key verification failed.\r\n", LinkFailure.unknownHostKey),
        (255, "No ED25519 host key is known for mini and you have requested strict checking.\r\nHost key verification failed.\r\n", .unknownHostKey),
        (255, "me@mini: Permission denied (publickey,password,keyboard-interactive).\r\n", .loginRefused),
        (255, "ssh: connect to host mini port 22: Connection refused\r\n", .connectionRefused),
        (255, "ssh: Could not resolve hostname mimi: nodename nor servname provided, or not known\r\n", .unknownHost),
        (255, "ssh: connect to host 10.0.0.9 port 22: Operation timed out\r\n", .timedOut),
        // A Mac that sleeps does not answer to its name either.
        (255, "ssh: Could not resolve hostname mini.local: nodename nor servname provided, or not known\r\n", .timedOut),
        (255, "ssh: connect to host 10.0.0.9 port 22: Network is unreachable\r\n", .noNetwork),
        (255, "Received disconnect from 10.0.0.9 port 22:2: Too many authentication failures\r\n", .loginRefused),
        (255, "@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\r\nHost key verification failed.\r\n", .changedHostKey),
        (255, "Connection timed out during banner exchange\r\nConnection to 10.0.0.9 port 22 timed out\r\n", .timedOut),
        (3, "", .engineStopped),
        (126, "zsh:1: permission denied: /Users/me/Library/Application Support/gh-runner/bin/gh-runner\n", .notInstalled),
        (127, "zsh:1: no such file or directory: /Users/me/Library/Application Support/gh-runner/bin/gh-runner\n", .notInstalled),
        (255, "", .lost("")),
        (1, "first\nsecond\n", .lost("second")),
        // Words of ssh in the output of another program do not count.
        (1, "open: Permission denied\n", .lost("open: Permission denied")),
    ])
    func whatSSHSays(status: Int32, complaint: String, failure: LinkFailure) {
        #expect(LinkFailure(sshStatus: status, complaint: complaint) == failure)
    }

    /// OpenSSH ends its lines with CR LF.
    @Test
    func theReasonIsTheLastLineOfSSH() {
        let complaint = "Warning: Permanently added 'mini' (ED25519) to the list of known hosts.\r\nssh: connect to host mini port 22: Broken pipe\r\n"
        #expect(LinkFailure(sshStatus: 255, complaint: complaint) == .lost("ssh: connect to host mini port 22: Broken pipe"))
    }

    @Test func theLoginProblemsHaveACommandThatSolvesThem() {
        #expect(LinkFailure.loginRefused.fix(for: .ssh("me@mini"), hasKey: true) == "ssh-copy-id me@mini")
        #expect(LinkFailure.loginRefused.fix(for: .ssh("mini"), hasKey: false) == "ssh-keygen -t ed25519 && ssh-copy-id mini")
        #expect(LinkFailure.unknownHostKey.fix(for: .ssh("mini"), hasKey: false) == "ssh mini exit")
        #expect(LinkFailure.changedHostKey.fix(for: .ssh("me@mini"), hasKey: true) == "ssh-keygen -R mini && ssh me@mini exit")
        #expect(LinkFailure.timedOut.fix(for: .ssh("mini"), hasKey: true) == nil)
    }

    /// The command runs in a shell, so the host must stay one word there.
    @Test func aHostCannotAddACommand() {
        #expect(LinkFailure.unknownHostKey.fix(for: .ssh("a;b'c"), hasKey: true) == #"ssh 'a;b'\''c' exit"#)
    }

    @Test func findsTheKeyOfThisMac() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ssh-\(UUID())", directoryHint: .isDirectory)
        #expect(!SSHConfig.hasKey(in: folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["config", "id_rsa", "known_hosts"] { try Data().write(to: folder.appending(path: name)) }
        #expect(!SSHConfig.hasKey(in: folder), "ssh-copy-id needs the public part")
        try Data().write(to: folder.appending(path: "id_ed25519.pub"))
        #expect(SSHConfig.hasKey(in: folder))
    }

    @Test func aVersionHintNamesTheMacToUpdate() {
        #expect(LinkFailure.otherVersion(theirs: engineProtocol + 1).hint(for: .ssh("mini")) == "Update Runnerlet on this Mac.")
        #expect(LinkFailure.otherVersion(theirs: engineProtocol - 1).hint(for: .ssh("mini")) == "Update Runnerlet on “mini”.")
    }
}

/// macOS refuses the option against SIGPIPE for a socket whose other end is
/// closed, and the signal ends the whole program.
@Test func aSocketThatIsClosedAlreadyEndsOnlyItsConnection() async throws {
    var ends: [Int32] = [0, 0]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    close(ends[1])
    let connection = LineConnection(read: ends[0], write: dup(ends[0]), limit: 100)
    #expect(await !connection.deliver(Data("hello".utf8)))
    connection.close()
}

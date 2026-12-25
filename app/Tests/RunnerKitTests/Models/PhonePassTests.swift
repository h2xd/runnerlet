import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

struct PhonePassTests {
    /// As the page writes it.
    private let text = #"{"name":"iPhone","page":"https://runnerlet.example/","endpoint":"https://web.push.apple.com/QAB","p256dh":"BP4z","auth":"BTBZ","key":"yfWP"}"#

    @Test func isReadFromAFileAndFromTheClipboard() throws {
        let pass = try #require(PhonePass(text: text))
        #expect(pass.name == "iPhone" && pass.endpoint.absoluteString == "https://web.push.apple.com/QAB" && pass.key == "yfWP")
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).runnerlet")
        try Data(text.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(PhonePass(file: file) == pass)
    }

    @Test func otherTextsAndFilesAreNone() {
        for other in ["", "hello", "{}", #"{"name":"iPhone"}"#, String(repeating: "x", count: 20_000)] { #expect(PhonePass(text: other) == nil) }
        #expect(PhonePass(file: URL(filePath: "/nowhere/iPhone.runnerlet")) == nil)
    }

    /// Both have the same ending, so a look inside tells them apart.
    @Test func anInvitationIsNoPassOfAPhone() throws {
        let key = try #require(SSHKey("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI" + String(repeating: "F", count: 43)))
        let invitation = Invitation(id: UUID(), name: "Mac mini", address: "ann@mac-mini.local", hostKey: key, key: "-----BEGIN OPENSSH PRIVATE KEY-----", expiresAt: .now)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).runnerlet")
        try invitation.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(PhonePass(file: file) == nil)
        try Data(text.utf8).write(to: file)
        #expect(throws: Invitation.Problem.self) { try Invitation(file: file) }
    }
}

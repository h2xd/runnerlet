import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine
@testable import RunnerKit

private func key(_ letter: String) -> SSHKey { SSHKey("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI" + String(repeating: letter, count: 43))! }

@Suite struct GuestBookTests {
    private let folder: TemporaryFolder
    private let book: GuestBook
    private let id = UUID()

    init() throws {
        folder = try TemporaryFolder()
        book = GuestBook(file: folder.url.appending(path: "ssh/authorized_keys"), paths: EnginePaths(data: URL(filePath: "/Users/ann/My Data")))
    }

    private var text: String { get throws { try String(contentsOf: book.file, encoding: .isoLatin1) } }

    private func write(_ text: String, mode: Int = 0o600) throws {
        try FileManager.default.createDirectory(at: book.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(FileManager.default.createFile(atPath: book.file.path, contents: text.data(using: .isoLatin1), attributes: [.posixPermissions: mode]))
    }

    private func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }

    @Test func anInvitationOnlyTradesItsKeyUntilItEnds() throws {
        #expect(try book.guests(at: t0) == [])
        try book.invite(id, key: key("A"), until: Date(timeIntervalSince1970: 1_800_003_600), at: t0)
        #expect(try text == """
            restrict,expiry-time="20270115090000Z",command="'/Users/ann/My Data/bin/gh-runner' 'welcome' '--guest' '\(id)' \
            '--keys' '\(book.file.path)' '--data-dir' '/Users/ann/My Data'" \(key("A").text) runnerlet-invitation \(id)

            """)
        #expect(try book.guests(at: t0) == [.init(id: id, expiresAt: t0 + .hours(1))])
        #expect(try book.guests(at: t0 + .hours(1)) == [])
        #expect(try mode(book.file) == 0o600)
        #expect(try mode(book.file.deletingLastPathComponent()) == 0o700)
    }

    @Test func aGuestGetsTheBridgeAndNothingElse() throws {
        try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0)
        try book.welcome(id, key: key("B"), name: "Zoë’s “Mac” \u{7}\n 100%\"", at: t0)
        let line = try text
        #expect(line.hasPrefix("restrict,command=\"'/Users/ann/My Data/bin/gh-runner' 'bridge' '--data-dir' '/Users/ann/My Data'\" \(key("B").text) runnerlet-guest \(id) "))
        #expect(!line.contains(key("A").text))
        #expect(line.count { $0 == "\n" } == 1 && line.allSatisfy(\.isASCII))
        #expect(try book.guests(at: .distantFuture) == [.init(id: id, name: "Zoë’s “Mac”  100%\"")])
    }

    @Test func anInvitationWorksOnceAndInTime() throws {
        let used = "This invitation was used already, or it is too old."
        try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0)
        #expect(throws: Invalid(used)) { try book.welcome(id, key: key("B"), name: "Late", at: t0 + .hours(1)) }
        #expect(throws: Invalid(used)) { try book.welcome(UUID(), key: key("B"), name: "Stranger", at: t0) }
        try book.welcome(id, key: key("B"), name: "First", at: t0)
        #expect(throws: Invalid(used)) { try book.welcome(id, key: key("C"), name: "Second", at: t0) }
        #expect(try book.guests(at: t0).map(\.name) == ["First"])
    }

    /// Whoever is in this file can log in, so a lost line locks somebody out.
    @Test func theLinesOfTheUserStayAsTheyAre() throws {
        let theirs = "# keys\r\n\n  ssh-rsa AAAAB3 caf\u{e9}\tme \nssh-ed25519 AAAA runnerlet-guest\ncommand=\"x\" ssh-ed25519 AAAA last"
        try write(theirs, mode: 0o644)
        try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0)
        #expect(try text.hasPrefix(theirs + "\nrestrict,"))
        #expect(try mode(book.file) == 0o644)
        try book.welcome(id, key: key("B"), name: "Laptop", at: t0)
        try book.remove(id, at: t0)
        #expect(try text == theirs + "\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path("ssh")) == ["authorized_keys"])
    }

    @Test func oldInvitationsGoWithTheNextChange() throws {
        try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0)
        let next = UUID()
        try book.invite(next, key: key("B"), until: t0 + .hours(3), at: t0 + .hours(2))
        #expect(try book.guests(at: t0).map(\.id) == [next])
        try book.remove(next, at: t0)
        #expect(try text == "")
    }

    @Test func aLinkStaysALink() throws {
        let real = folder.url.appending(path: "dotfiles")
        try "ssh-rsa AAAAB3 me\n".write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: book.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: book.file, withDestinationURL: real)
        try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0)
        #expect(try String(contentsOf: real, encoding: .utf8).hasPrefix("ssh-rsa AAAAB3 me\nrestrict,"))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: book.file.path) == real.path)
    }

    /// Each guest comes in through a process of its own.
    @Test func changesAtTheSameTimeAllCount() async throws {
        let ids = (0..<20).map { _ in UUID() }
        try await withThrowingTaskGroup { group in
            for id in ids { group.addTask { [book] in try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0) } }
            try await group.waitForAll()
        }
        #expect(try Set(book.guests(at: t0).map(\.id)) == Set(ids))
    }

    @Test(arguments: ["", "ssh-ed25519", "ssh-ed25519 AAAA\n", "ssh-rsa " + String(repeating: "A", count: 68), "x\n"])
    func aGuestWithoutAKeyIsNotLetIn(said: String) throws {
        try book.invite(id, key: key("A"), until: t0 + .hours(1), at: t0)
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(said.utf8))
        try pipe.fileHandleForWriting.close()
        #expect(throws: Invalid("The other Mac sent no key.")) { try Guests.welcome(id, into: book, from: pipe.fileHandleForReading, at: t0) }
        #expect(try book.guests(at: t0).map(\.name) == [nil])
    }

    /// Otherwise a key could bring options or a second line along.
    @Test func aKeyIsOneWordOfAKnownForm() {
        let good = key("A").text
        #expect(SSHKey(good + " ann@mac\nmore")?.text == good)
        for bad in [good + "=", " " + good, "restrict " + good, String(good.dropLast())] { #expect(SSHKey(bad) == nil, "\(bad)") }
    }
}

@Suite struct GuestAnswerTests {
    @Test func invitesAndTakesBack() async throws {
        let rig = try ServingRig()
        let invitation = try await rig.ask(.invite)
        #expect(invitation.name == "Runner Mac" && invitation.address == rig.door.address && invitation.hostKey == FakeRemoteLogin.key)
        #expect(invitation.expiresAt == ServingRig.start + .hours(1))
        #expect(invitation.key.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----"))
        #expect(try await rig.ask(.guests) == GuestList(guests: [.init(id: invitation.id, expiresAt: invitation.expiresAt)], isRemoteLoginOn: true))
        #expect(try await rig.ask(.removeGuest(invitation.id)).message == "The invitation does not work any more.")

        try rig.book.invite(invitation.id, key: key("A"), until: .distantFuture, at: ServingRig.start)
        try rig.book.welcome(invitation.id, key: key("B"), name: "Laptop", at: ServingRig.start)
        #expect(try await rig.ask(.guests).guests == [.init(id: invitation.id, name: "Laptop")])
        #expect(try await rig.ask(.removeGuest(invitation.id)).message == "Laptop may not watch any more.")
        #expect(try await rig.ask(.guests).guests == [])
        #expect(try rig.store.events(EventQuery(group: .setup), limit: 5).map(\.text) == ["Laptop may not watch any more", "invited another Mac to watch"])
    }

    @Test func withoutRemoteLoginThereIsNoInvitation() async throws {
        let rig = try ServingRig()
        rig.door.turn(on: false)
        #expect(await rig.refusal(.invite) == "Remote Login is off on this Mac.")
        #expect(try await rig.ask(.guests) == GuestList(guests: [], isRemoteLoginOn: false))
    }

    @Test func anotherMacCannotInviteOrRemove() {
        for request in [EngineRequest.guests, .invite, .removeGuest(UUID())] { #expect(!request.isForWatchers) }
    }
}

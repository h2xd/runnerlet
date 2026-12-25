import CryptoKit
import Foundation
import RunnerWire
import Testing

@testable import EngineFakes
@testable import RunnerEngine

private struct Bench {
    let store = try! Store.empty()
    let notifier = FakeNotifier()
    let clock = FakeClock()
    var phones: PhoneBook { PhoneBook(store: store, notifier: notifier, clock: clock, machine: "Mac mini") }
    let hello = PushMessage(title: "Hello", body: "", priority: .normal)

    var names: [String] { get throws { try phones.list().phones.map(\.name) } }
}

struct PhoneBookTests {
    @Test func aPhoneIsSavedOnceItGotAFirstMessage() async throws {
        let bench = Bench()
        let phone = FakePhone(" My\n iPhone ").pass
        bench.notifier.hooks["My iPhone"] = { throw PushError.refused("Apple refused the message (403)") }
        await #expect(throws: Invalid("The first message did not get through: Apple refused the message (403).")) { try await bench.phones.add(phone) }
        bench.notifier.hooks["My iPhone"] = { throw PushError.gone }
        await #expect(throws: Invalid.self) { try await bench.phones.add(phone) }
        #expect(try bench.phones.isEmpty())

        bench.notifier.hooks["My iPhone"] = nil
        #expect(try await bench.phones.add(phone).name == "My iPhone")
        #expect(try bench.phones.list().phones == [Phone(id: 1, name: "My iPhone", addedAt: bench.clock.now)])
        #expect(bench.notifier.sent.map(\.title) == ["My iPhone is connected"])
    }

    @Test func theSamePhoneIsNeverThereTwice() async throws {
        let bench = Bench()
        var phone = FakePhone("iPhone").pass
        _ = try await bench.phones.add(phone)
        phone.name = "Work phone"
        _ = try await bench.phones.add(phone)
        _ = try await bench.phones.add(FakePhone("iPad").pass)
        #expect(try bench.names == ["Work phone", "iPad"])
        #expect(try bench.store.phones().first?.pass == phone)
    }

    @Test func oneThatFailsDoesNotKeepTheOthersFromHearing() async throws {
        let bench = Bench()
        for name in ["one", "two", "three"] { try bench.store.addPhone(FakePhone(name).pass, at: bench.clock.now) }
        bench.notifier.hooks["one"] = { throw PushError.unreachable("no net") }
        try await bench.phones.tell(bench.hello)
        #expect(bench.notifier.phones == ["two", "three"])

        for name in ["two", "three"] { bench.notifier.hooks[name] = { throw PushError.unreachable("no net") } }
        await #expect(throws: PushError.unreachable("no net")) { try await bench.phones.tell(bench.hello) }
        #expect(try bench.names.count == 3)
    }

    @Test func aPhoneThatIsGoneLeavesTheList() async throws {
        let bench = Bench()
        for name in ["one", "two"] { try bench.store.addPhone(FakePhone(name).pass, at: bench.clock.now) }
        bench.notifier.hooks["one"] = { throw PushError.gone }
        try await bench.phones.tell(bench.hello)
        #expect(try bench.names == ["two"])
        #expect(try bench.store.events(limit: 9).map(\.text) == ["removed one, which takes no messages any more"])

        try await bench.phones.test(2)
        #expect(bench.notifier.sent.last?.title == "It works")
        bench.notifier.hooks["two"] = { throw PushError.gone }
        await #expect(throws: Invalid.self) { try await bench.phones.test(2) }
        #expect(try bench.phones.isEmpty())
        try await bench.phones.tell(bench.hello)
    }

    /// The pass comes from outside, and the engine connects to what is in it.
    @Test func aPassThatIsNotFromAppleIsRefused() throws {
        let good = FakePhone().pass
        #expect(try good.checked() == good)
        let edits: [(inout PhonePass) -> Void] = [
            { $0.name = " \n" }, { $0.name = String(repeating: "x", count: 41) },
            { $0.endpoint = URL(string: "https://example.com/x")! }, { $0.endpoint = URL(string: "https://push.apple.com.example.com/x")! },
            { $0.endpoint = URL(string: "https://evilpush.apple.com/x")! }, { $0.endpoint = URL(string: "http://web.push.apple.com/x")! },
            { $0.endpoint = URL(string: "https://web.push.apple.com:8080/x")! }, { $0.endpoint = URL(string: "https://a:b@web.push.apple.com/x")! },
            { $0.page = URL(string: "javascript:alert(1)")! }, { $0.page = URL(string: "https://example.com/#x")! },
            { $0.p256dh = "AAAA" }, { $0.p256dh = Data([4] + [UInt8](repeating: 1, count: 64)).base64url },
            { $0.auth = "AAAA" }, { $0.key = "" }, { $0.key = Data(count: 32).base64url },
        ]
        for (number, edit) in edits.enumerated() {
            var bad = good
            edit(&bad)
            #expect(throws: Invalid.self, "edit \(number)") { try bad.checked() }
        }
    }
}

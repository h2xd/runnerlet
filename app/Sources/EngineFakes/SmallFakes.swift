import RunnerWire
import Synchronization
@testable import RunnerEngine

/// Keeps the messages instead of sending them.
final class FakeNotifier: Notifier {
    struct Sent: Equatable {
        var message: PushMessage
        var phone: String
    }

    let hooks = Hooks<String>()
    private let all = Mutex<[Sent]>([])

    var sent: [PushMessage] { all.withLock { $0.map(\.message) } }
    /// The names of the phones, in the order of `sent`.
    var phones: [String] { all.withLock { $0.map(\.phone) } }

    /// The hook with the name of the phone runs first.
    func send(_ message: PushMessage, to phone: PhonePass) async throws {
        try await hooks.run(phone.name)
        all.withLock { $0.append(Sent(message: message, phone: phone.name)) }
    }
}

/// The ssh server of a made-up Mac. It is on until it is switched off.
final class FakeRemoteLogin: RemoteLogin {
    static let key = SSHKey("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI" + String(repeating: "F", count: 43))!

    let address: String
    private let open = Mutex(true)

    init(address: String = "ann@runner-mac.local") { self.address = address }

    func turn(on: Bool) { open.withLock { $0 = on } }

    func isOn() async -> Bool { open.withLock { $0 } }
    func hostKey() async throws -> SSHKey {
        guard await isOn() else { throw Invalid("Remote Login is off on this Mac.") }
        return Self.key
    }
}

/// A Mac whose counters stand still until they are changed.
final class FakeMac: MacCounters {
    struct State: Sendable {
        var memory: MacMemory? = MacMemory(pressure: .normal, freePercent: 60, swapUsedBytes: 0)
        var cpu: CPUTicks? = CPUTicks(busy: 0, idle: 0)
    }
    struct Unreadable: Error {}

    private let state = Mutex(State())

    func change(_ work: (inout State) -> Void) { state.withLock { work(&$0) } }

    /// Nil makes a counter unreadable.
    func memory() throws -> MacMemory { try state.withLock { try $0.memory.orThrow() } }
    func cpu() throws -> CPUTicks { try state.withLock { try $0.cpu.orThrow() } }
}

extension Optional {
    fileprivate func orThrow() throws -> Wrapped {
        guard let self else { throw FakeMac.Unreadable() }
        return self
    }
}

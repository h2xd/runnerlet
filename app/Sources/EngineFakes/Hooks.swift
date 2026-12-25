import Synchronization

/// Steps in front of the calls of a fake, to make one fail or wait.
final class Hooks<Call: Hashable & Sendable>: Sendable {
    typealias Hook = @Sendable () async throws -> Void
    private let hooks = Mutex<[Call: Hook]>([:])

    subscript(call: Call) -> Hook? {
        get { hooks.withLock { $0[call] } }
        set { hooks.withLock { $0[call] = newValue } }
    }

    func run(_ call: Call) async throws { try await self[call]?() }
}

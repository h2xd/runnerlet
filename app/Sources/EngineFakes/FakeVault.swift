import Foundation
import Synchronization
@testable import RunnerEngine

/// A keychain in memory. The user says yes to every question, unless a hook
/// says no.
final class FakeVault: Vault {
    enum Call: Hashable, Sendable { case ask, remove }

    struct Item: Sendable, Equatable {
        var name: String
        var secret: String
        /// Whether another build of the engine made it.
        var isLocked = false
    }

    struct State: Sendable {
        var items: [String: Item] = [:]
        /// What every quiet call throws, like the one of a locked keychain.
        var failure: VaultError?
        /// How many items it takes.
        var limit: Int?
        /// How often a secret was asked for without the user.
        var reads = 0
        /// The names in the questions to the user.
        var questions: [String] = []
        fileprivate var isAsking = false
    }

    let hooks = Hooks<Call>()
    private let state = Mutex(State())

    var now: State { state.withLock { $0 } }
    func change<T: Sendable>(_ work: (inout State) -> T) -> T { state.withLock { work(&$0) } }

    /// The secrets of all items, sorted.
    var secrets: [String] { now.items.values.map(\.secret).sorted() }
    /// As after an update of the app.
    func lockItems() { change { state in state.items = state.items.mapValues { Item(name: $0.name, secret: $0.secret, isLocked: true) } } }

    func add(_ secret: String, name: String) throws(VaultError) -> String {
        try quietly { state throws(VaultError) in
            guard state.items.count < state.limit ?? .max else { throw .failed("no room") }
            let key = UUID().uuidString
            state.items[key] = Item(name: name, secret: secret)
            return key
        }
    }

    func secret(_ key: String) throws(VaultError) -> String {
        try quietly { state throws(VaultError) in
            state.reads += 1
            guard let item = state.items[key] else { throw .missing }
            guard !item.isLocked else { throw .locked }
            return item.secret
        }
    }

    func askForSecret(_ key: String) async throws(VaultError) -> String {
        try state.withLock { state throws(VaultError) in
            guard !state.isAsking else { throw .busy }
            state.isAsking = true
            if let item = state.items[key] { state.questions.append(item.name) }
        }
        defer { change { $0.isAsking = false } }
        try await run(.ask)
        guard let item = now.items[key] else { throw .missing }
        change { $0.failure = nil }
        return item.secret
    }

    func remove(_ key: String) async throws(VaultError) {
        try await run(.remove)
        change { $0.items[key] = nil }
    }

    private func quietly<T: Sendable>(_ work: (inout State) throws(VaultError) -> T) throws(VaultError) -> T {
        try state.withLock { state throws(VaultError) in
            guard !state.isAsking else { throw .busy }
            if let failure = state.failure { throw failure }
            return try work(&state)
        }
    }

    private func run(_ call: Call) async throws(VaultError) {
        do {
            try await hooks.run(call)
        } catch {
            throw error as? VaultError ?? .failed(error.reason)
        }
    }
}

extension FakeVault {
    /// Gives a token its secret, as if the user had pasted it when they added
    /// the token.
    func keep(_ secret: String, for id: TokenRow.ID, in store: Store) throws {
        let token = try store.token(id)
        try store.saveSecret(ofToken: id, key: add(secret, name: token.name), at: token.savedAt)
    }

    func secret(of id: TokenRow.ID, in store: Store) throws -> String? { try store.token(id).vaultKey.flatMap { now.items[$0]?.secret } }
}

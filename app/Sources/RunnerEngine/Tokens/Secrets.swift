import Foundation

/// The secrets of the tokens. They lie in the vault, and in memory from the
/// first look on, so that a poll does not ask macOS every time.
actor Secrets {
    /// One that macOS keeps back is tried again after this. It opens on its
    /// own when the user unlocks the keychain.
    private static let rest: Duration = .minutes(1)

    private struct Closed {
        var error: VaultError
        var until: Date
    }

    private let store: Store
    private let vault: any Vault
    private let clock: any EngineClock

    /// Both by the key in the vault, which never gets another secret.
    private var open: [String: String] = [:]
    private var closed: [String: Closed] = [:]
    private var isAsking = false

    init(store: Store, vault: any Vault, clock: any EngineClock) { (self.store, self.vault, self.clock) = (store, vault, clock) }

    /// Throws a `VaultError` when it cannot be read.
    func secret(of id: TokenRow.ID) throws -> String {
        guard let key = try store.token(id).vaultKey else { throw VaultError.missing }
        if let secret = open[key] { return secret }
        if let last = closed[key], last.until > clock.now { throw last.error }
        do throws(VaultError) {
            let secret = try vault.secret(key)
            if closed.removeValue(forKey: key) != nil { Log.info("token \(id) can be read again") }
            open[key] = secret
            return secret
        } catch .busy {
            throw closed[key]?.error ?? .busy
        } catch {
            if closed[key]?.error != error { Log.warning("read token \(id): \(error.reason)") }
            closed[key] = Closed(error: error, until: clock.now + Self.rest)
            throw error
        }
    }

    /// Why a token cannot be read. Nil when it can, or when nobody knows yet.
    func trouble(of id: TokenRow.ID) -> VaultError? {
        do {
            _ = try secret(of: id)
            return nil
        } catch {
            return error as? VaultError == .busy ? nil : error as? VaultError
        }
    }

    /// Replaces the secret of a token. The new one becomes an item of its own,
    /// so that it belongs to this build of the engine.
    func save(_ secret: String, for id: TokenRow.ID) async throws {
        guard !isAsking else { throw VaultError.busy }
        try await put(secret, for: id) { [store, clock] key in try store.saveSecret(ofToken: id, key: key, at: clock.now) }
    }

    /// The repositories that had the token have none after this.
    func delete(_ id: TokenRow.ID) async throws {
        guard !isAsking else { throw VaultError.busy }
        let key = try store.token(id).vaultKey
        try store.deleteToken(id)
        if let key { await remove(key) }
    }

    /// Lets macOS ask the user about each token that it keeps back, and throws
    /// at the first no. What the user allows is saved again as an item of this
    /// build. Otherwise macOS would ask once more after the next start, unless
    /// they allowed it for good.
    func unlock() async throws {
        guard !isAsking else { throw VaultError.busy }
        isAsking = true
        defer { isAsking = false }
        for token in try store.tokens() {
            guard let key = token.vaultKey, let trouble = trouble(of: token.id), trouble != .missing else { continue }
            let secret: String
            do throws(VaultError) {
                secret = try await vault.askForSecret(key)
            } catch .missing {
                closed[key] = nil
                continue
            }
            (open[key], closed[key]) = (secret, nil)
            do {
                try await put(secret, for: token.id) { [store] key in try store.moveSecret(ofToken: token.id, to: key) }
            } catch {
                Log.warning("save token \(token.id) again: \(error.reason)")
            }
        }
    }

    private func put(_ secret: String, for id: TokenRow.ID, note: (String) throws -> Void) async throws {
        let token = try store.token(id)
        let key = try vault.add(secret, name: token.name)
        do {
            try note(key)
        } catch {
            await remove(key)
            throw error
        }
        open[key] = secret
        if let old = token.vaultKey { await remove(old) }
    }

    /// Goes on when the task is cancelled. An item that stays behind harms
    /// nobody, since other programs cannot read it.
    private func remove(_ key: String) async {
        (open[key], closed[key]) = (nil, nil)
        await Task { [vault] in
            do {
                try await vault.remove(key)
            } catch {
                Log.warning("remove a token from the keychain: \(error.reason)")
            }
        }.value
    }
}

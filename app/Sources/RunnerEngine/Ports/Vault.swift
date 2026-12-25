/// A safe place for the secrets of the tokens. Each secret lies there under a
/// key of its own, and only the key is in the database.
protocol Vault: Sendable {
    /// Keeps a secret and returns its new key. The user finds it by `name` in
    /// the list of their passwords.
    func add(_ secret: String, name: String) throws(VaultError) -> String
    /// Never asks the user.
    func secret(_ key: String) throws(VaultError) -> String
    /// Lets macOS ask the user, who may take minutes.
    func askForSecret(_ key: String) async throws(VaultError) -> String
    /// A secret that is not there is removed already.
    func remove(_ key: String) async throws(VaultError)
}

/// No text in it ever holds a secret.
enum VaultError: Error, Equatable {
    case missing
    /// macOS keeps it back: another build of the engine saved it, or the whole
    /// keychain is locked.
    case locked
    /// macOS asks the user at this moment, and nothing else goes on until they
    /// answer.
    case busy
    case failed(String)
}

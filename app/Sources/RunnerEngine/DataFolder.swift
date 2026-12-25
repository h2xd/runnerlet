import Foundation
import RunnerWire

/// Keeps other engines away from a data folder for as long as this is there.
/// The lock also ends when the program crashes.
final class FolderLock: Sendable {
    private let file: Int32

    init(_ folder: EnginePaths) throws {
        let path = folder.lock.path
        file = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Invalid("\(path) cannot be opened: \(String(cString: strerror(errno))).") }
        // `deinit` closes the file, also after a throw.
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else { throw Invalid("Another runner uses the folder \(folder.data.path).") }
    }

    /// A child process that starts right now has a copy of the file for a
    /// moment, so closing it alone does not end the lock.
    deinit {
        flock(file, LOCK_UN)
        close(file)
    }
}

extension EnginePaths {
    func createFolder() throws {
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Copies the repositories, tokens, settings and history of an older
    /// install to this folder, which has no data yet, and its tokens to the
    /// vault. The old folder stays as it is. The database comes last, so a
    /// folder with one is complete, and one without it has nothing in the
    /// vault.
    func adopt(from old: EnginePaths, into vault: any Vault) async throws {
        let files = FileManager.default
        guard files.fileExists(atPath: old.database.path) else { throw Invalid("There is no older runner in \(old.data.path).") }
        try createFolder()
        let locks = try [FolderLock(old), FolderLock(self)]
        defer { withExtendedLifetime(locks) {} }
        guard !files.fileExists(atPath: database.path) else { throw Invalid("The folder \(data.path) has data already.") }
        // An earlier version kept the tokens in files here too.
        if files.fileExists(atPath: tokens.path) { try files.removeItem(at: tokens) }
        let copy = data.appending(path: "gh-runner.db.new")
        // SQLite would take the changes next to an older copy for its own.
        func removeCopy() { for end in ["", "-wal", "-shm"] { try? files.removeItem(atPath: copy.path + end) } }
        removeCopy()
        var keys: [String] = []
        do {
            try Store.copy(from: old.database.path, to: copy.path)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            try Self.moveTokens(of: OldTokenFiles(folder: old.tokens), to: vault, in: copy, &keys)
            try files.moveItem(at: copy, to: database)
            removeCopy()
        } catch {
            for key in keys { try? await vault.remove(key) }
            removeCopy()
            throw error
        }
    }

    /// Leaves the database whole and closed. `keys` gets what is in the
    /// vault after this, also when it throws. A token without a file has no
    /// key, and the app asks for it.
    private static func moveTokens(of old: OldTokenFiles, to vault: any Vault, in database: URL, _ keys: inout [String]) throws {
        let store = try Store(path: database.path)
        for token in try store.tokens() {
            guard let secret = try old.secret(of: token.id) else { continue }
            let key: String
            do {
                key = try vault.add(secret.text, name: token.name)
            } catch {
                throw Invalid("The keychain does not take the token “\(token.name)”: \(error.reason).")
            }
            keys.append(key)
            try store.adoptSecret(ofToken: token.id, key: key, savedAt: secret.savedAt)
        }
        try store.mergeChanges()
    }

    /// Deletes the tokens of this folder, those in the vault and those that an
    /// older version keeps in files. The database stays as it is, also the one
    /// of an older version. A folder with neither is not touched.
    func forgetTokens(in vault: any Vault) async throws {
        let files = FileManager.default
        let (hasData, hasFiles) = (files.fileExists(atPath: database.path), files.fileExists(atPath: tokens.path))
        guard hasData || hasFiles else { return }
        let lock = try FolderLock(self)
        defer { withExtendedLifetime(lock) {} }
        // First, because every program can read them.
        if hasFiles { try files.removeItem(at: tokens) }
        guard hasData else { return }
        let keys: [String]
        do {
            keys = try Store.vaultKeys(at: database.path)
        } catch {
            throw Invalid("Some tokens may still be in the keychain, because the database cannot be read: \(error.reason).")
        }
        var failure: VaultError?
        for key in keys {
            do {
                try await vault.remove(key)
            } catch {
                failure = error
            }
        }
        if let failure { throw Invalid("Some tokens are still in the keychain: \(failure.reason).") }
    }
}

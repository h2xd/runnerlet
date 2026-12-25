import Foundation
import Security
import Synchronization

/// The keychain of macOS. An item gives its secret only to the program that
/// made it. The app has no certificate, so for macOS every build with other
/// code is another program.
struct KeychainVault: Vault {
    enum Keychain: Sendable {
        /// The one of the user, which is open while they are logged in.
        case login
        case file(String)
    }

    private static let service = "Runnerlet"
    private static let toolLimit: Duration = .seconds(10)
    /// Whether macOS may ask the user now. It has one switch for the whole
    /// process, so all vaults share this, and nobody reads quietly while it
    /// is on.
    private static let mayAsk = Mutex(false)
    private static var old: any OldKeychainCalls.Type { OldCalls.self }

    private let keychain: Keychain

    init(_ keychain: Keychain) { self.keychain = keychain }

    func add(_ secret: String, name: String) throws(VaultError) -> String {
        let key = UUID().uuidString
        var item = item(key)
        item[kSecAttrLabel] = "\(Self.service): \(name)"
        item[kSecAttrDescription] = "GitHub token"
        item[kSecValueData] = Data(secret.utf8)
        if let file { item[kSecUseKeychain] = file }
        let status = try Self.quietly { SecItemAdd(item as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Self.error(status) }
        return key
    }

    func secret(_ key: String) throws(VaultError) -> String { try Self.quietly { read(key) }.get() }

    /// The question blocks its thread, so it gets one that no task needs.
    func askForSecret(_ key: String) async throws(VaultError) -> String {
        try Self.mayAsk.withLock { mayAsk throws(VaultError) in
            guard !mayAsk else { throw .busy }
            mayAsk = true
            Self.old.allowQuestions(true)
        }
        let answer = await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let answer = read(key)
                Self.mayAsk.withLock { mayAsk in
                    mayAsk = false
                    Self.old.allowQuestions(false)
                }
                done.resume(returning: answer)
            }
        }
        return try answer.get()
    }

    func remove(_ key: String) async throws(VaultError) {
        let status = try Self.quietly { SecItemDelete(search(key) as CFDictionary) }
        guard status != errSecSuccess, status != errSecItemNotFound else { return }
        try await removeWithTool(key)
    }

    /// Apple's own tool may also delete the items of another build.
    private func removeWithTool(_ key: String) async throws(VaultError) {
        var arguments = ["delete-generic-password", "-s", Self.service, "-a", key]
        if case .file(let path) = keychain { arguments.append(path) }
        let tool = Command(executable: URL(filePath: "/usr/bin/security"), arguments: arguments, grace: .seconds(1))
        let result: Command.Result
        do {
            result = try await withTimeout(Self.toolLimit) { try await tool.run() }
        } catch {
            throw .failed("security: \(error.reason)")
        }
        // The tool ends with the last byte of the error code.
        let notFound = errSecItemNotFound & 0xFF
        guard result.succeeded || result.status == notFound else { throw .failed("security: \(result.ending)") }
    }

    private func read(_ key: String) -> Result<String, VaultError> {
        var query = search(key)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        guard status == errSecSuccess, let data = found as? Data else { return .failure(Self.error(status)) }
        return .success(String(decoding: data, as: UTF8.self))
    }

    private func item(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: key]
    }

    private func search(_ key: String) -> [CFString: Any] {
        var query = item(key)
        if let file { query[kSecMatchSearchList] = [file] }
        return query
    }

    private var file: SecKeychain? {
        guard case .file(let path) = keychain else { return nil }
        guard let file = Self.old.keychain(at: path) else {
            // Without it, macOS would take the keychain of the user.
            fatalError("no memory for the keychain \(path)")
        }
        return file
    }

    private static func quietly<T>(_ work: () -> T) throws(VaultError) -> T {
        try mayAsk.withLock { mayAsk throws(VaultError) in
            guard !mayAsk else { throw .busy }
            old.allowQuestions(false)
            return work()
        }
    }

    private static func error(_ status: OSStatus) -> VaultError {
        switch status {
        case errSecItemNotFound: .missing
        // What macOS answers for a locked keychain, for an item of another
        // program, and when the user says no.
        case errSecAuthFailed, errSecInteractionNotAllowed, errSecUserCanceled: .locked
        default: .failed("keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "error") (\(status))")
        }
    }
}

/// Two calls that Apple calls deprecated. What replaces them, the data
/// protection keychain, needs a certificate from Apple. Behind a protocol they
/// give no warning at every use.
private protocol OldKeychainCalls {
    static func allowQuestions(_ allowed: Bool)
    static func keychain(at path: String) -> SecKeychain?
}

private enum OldCalls: OldKeychainCalls {
    @available(macOS, deprecated: 10.10)
    static func allowQuestions(_ allowed: Bool) { SecKeychainSetUserInteractionAllowed(allowed) }

    @available(macOS, deprecated: 10.10)
    static func keychain(at path: String) -> SecKeychain? {
        var keychain: SecKeychain?
        SecKeychainOpen(path, &keychain)
        return keychain
    }
}

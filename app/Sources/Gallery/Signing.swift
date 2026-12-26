import CryptoKit
import Foundation
import RunnerKit
import Security

// The key that signs the updates, in the login keychain of the Mac that makes the
// releases. See scripts/release.sh.

private let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Runnerlet update key", kSecAttrAccount: "h2xd/runnerlet"]

private struct KeyProblem: Error, CustomStringConvertible {
    var description: String
    init(_ what: String, _ status: OSStatus = 0) {
        description = status == 0 ? what : "\(what) \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"
    }
}

/// Makes the key once, and prints its public half for `UpdateSeal`.
func makeUpdateKey() throws {
    // Asks only whether it is there, so macOS does not ask for the password.
    guard SecItemCopyMatching(item as CFDictionary, nil) == errSecItemNotFound else { throw KeyProblem("There is a key already, and the apps out there trust only that one.") }
    // Trusts no program, so macOS asks before each release.
    var access: SecAccess?
    var status = SecAccessCreate("Runnerlet update key" as CFString, [] as CFArray, &access)
    guard status == errSecSuccess, let access else { throw KeyProblem("No access rule.", status) }
    let key = Curve25519.Signing.PrivateKey()
    var new = item
    new[kSecValueData] = Data(key.rawRepresentation.base64EncodedString().utf8)
    new[kSecAttrAccess] = access
    status = SecItemAdd(new as CFDictionary, nil)
    guard status == errSecSuccess else { throw KeyProblem("The keychain did not take the key.", status) }
    print(key.publicKey.rawRepresentation.base64EncodedString())
}

/// Writes the signature next to the file.
func sign(_ file: URL) throws {
    var question = item
    question[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(question as CFDictionary, &found)
    guard status == errSecSuccess, let words = found as? Data, let bytes = Data(base64Encoded: words) else { throw KeyProblem("The keychain did not give the key for updates.", status) }
    let sum = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    let seal = try UpdateSeal.make(sha256: sum, key: Curve25519.Signing.PrivateKey(rawRepresentation: bytes))
    guard UpdateSeal.fits(seal, sha256: sum) else { throw KeyProblem("The key in the keychain is not the one that the app trusts.") }
    try "\(seal)\n".write(to: file.appendingPathExtension("signature"), atomically: true, encoding: .utf8)
}

import CryptoKit
import Foundation
import RunnerWire

@testable import RunnerEngine

/// A phone that gave its pass to an engine, and can open what comes in.
struct FakePhone {
    struct Unreadable: Error {}

    let keys = P256.KeyAgreement.PrivateKey()
    let signer = P256.Signing.PrivateKey()
    let auth = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    var pass: PhonePass

    init(_ name: String = "iPhone", host: String = "web.push.apple.com") {
        pass = PhonePass(
            name: name, page: URL(string: "https://runnerlet.example/")!, endpoint: URL(string: "https://\(host)/\(UUID().uuidString)")!,
            p256dh: keys.publicKey.x963Representation.base64url, auth: auth.base64url, key: signer.rawRepresentation.base64url)
    }

    /// The other half of RFC 8291.
    func open(_ message: Data) throws -> Data {
        let salt = message.prefix(16)
        let (theirs, box) = (message.dropFirst(21).prefix(65), message.dropFirst(86))
        guard Array(message.dropFirst(16).prefix(5)) == [0, 0, 16, 0, 65], box.count > 16 else { throw Unreadable() }
        let shared = try keys.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: theirs))
        let start = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: auth, sharedInfo: Data("WebPush: info\0".utf8) + keys.publicKey.x963Representation + theirs, outputByteCount: 32)
        func derived(_ name: String, _ count: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: start, salt: salt, info: Data("Content-Encoding: \(name)\0".utf8), outputByteCount: count)
        }
        let nonce = try derived("nonce", 12).withUnsafeBytes { try AES.GCM.Nonce(data: $0) }
        let words = try AES.GCM.open(
            AES.GCM.SealedBox(nonce: nonce, ciphertext: box.dropLast(16), tag: box.suffix(16)), using: derived("aes128gcm", 16))
        guard words.last == 2 else { throw Unreadable() }
        return words.dropLast()
    }
}

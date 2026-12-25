import CryptoKit
import Foundation
import RunnerWire

/// Sends messages with Web Push, through the same service of Apple that
/// brings the messages of every app. Apple passes them on but cannot read
/// them, because each one is closed for its phone.
actor WebPush: Notifier {
    /// How long Apple keeps a message for a phone that is off.
    private static let shelfLife: Duration = .days(1)
    /// Apple takes a ticket for a day at most, and does not want a new one
    /// more than once an hour.
    private static let ticketLife: Duration = .hours(12)
    private static let ticketUse: Duration = .hours(6)
    /// Apple's limit of 4 KB, without what closing the message adds.
    private static let maxWords = 4096 - 103

    private struct Ticket {
        var text: String
        var madeAt: Date
    }

    /// What the message is about says which Mac sent it.
    private let machine: String
    private let clock: any EngineClock
    private let session: URLSession
    /// By the key that signed them.
    private var tickets: [String: Ticket] = [:]

    init(from machine: String, clock: any EngineClock = SystemClock(), configuration: URLSessionConfiguration = .ephemeral) {
        (self.machine, self.clock) = (machine, clock)
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        session = URLSession(configuration: configuration)
    }

    func send(_ message: PushMessage, to phone: PhonePass) async throws {
        var request = URLRequest(url: phone.endpoint)
        request.httpMethod = "POST"
        request.httpBody = try Self.closed(words(of: message, page: phone.page), for: phone)
        request.setValue("aes128gcm", forHTTPHeaderField: "Content-Encoding")
        request.setValue(String(Int(Self.shelfLife.seconds)), forHTTPHeaderField: "TTL")
        request.setValue(message.priority.rawValue, forHTTPHeaderField: "Urgency")
        let key = try P256.Signing.PrivateKey(rawRepresentation: Data(base64url: phone.key) ?? Data())
        let ticket = try ticket(for: phone, signedWith: key)
        request.setValue("vapid t=\(ticket), k=\(key.publicKey.x963Representation.base64url)", forHTTPHeaderField: "Authorization")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            throw PushError.unreachable("Apple’s push service cannot be reached")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return
        case 410: throw PushError.gone
        default:
            struct Refusal: Decodable { var reason: String }
            let why = (try? JSONDecoder().decode(Refusal.self, from: data))?.reason.filter { $0.isASCII && $0.isLetter }.prefix(40)
            throw PushError.refused("Apple refused the message (\(status)\(why.map { " \($0)" } ?? ""))")
        }
    }

    /// What Safari shows without any code of the page. A tap opens the page
    /// with the whole message behind the #, which never leaves the phone.
    private func words(of message: PushMessage, page: URL) throws -> Data {
        struct Letter: Encodable { var title, body, from: String; var at: Int }
        struct Notification: Encodable { var title, body: String; var navigate: String; var silent: Bool }
        struct Push: Encodable { var web_push = 8030; var notification: Notification }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var body = message.body
        while true {
            let letter = Letter(title: message.title, body: body, from: machine, at: Int(clock.now.timeIntervalSince1970))
            let push = Push(notification: Notification(
                title: message.title, body: body, navigate: "\(page.absoluteString)#\(try encoder.encode(letter).base64url)",
                silent: message.priority == .low))
            let words = try encoder.encode(push)
            if words.count <= Self.maxWords || body.isEmpty { return words }
            body = String(body.prefix(body.count * 3 / 4))
        }
    }

    /// Proves to Apple that the page of the phone wanted these messages
    /// (RFC 8292).
    private func ticket(for phone: PhonePass, signedWith key: P256.Signing.PrivateKey) throws -> String {
        let now = clock.now
        if let old = tickets[phone.key], (.zero..<Self.ticketUse).contains(now.since(old.madeAt)) { return old.text }
        struct Head: Encodable { var alg = "ES256", typ = "JWT" }
        struct Claims: Encodable { var aud, sub: String; var exp: Int }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let claims = Claims(
            aud: "https://\(phone.endpoint.host() ?? "")", sub: phone.page.absoluteString,
            exp: Int((now + Self.ticketLife).timeIntervalSince1970))
        let said = "\(try encoder.encode(Head()).base64url).\(try encoder.encode(claims).base64url)"
        let ticket = Ticket(text: "\(said).\(try key.signature(for: Data(said.utf8)).rawRepresentation.base64url)", madeAt: now)
        tickets[phone.key] = ticket
        return ticket.text
    }

    /// Closes the words so that only the phone can open them (RFC 8291). Every
    /// message gets a key and a salt of its own.
    static func closed(
        _ words: Data, for phone: PhonePass, with mine: P256.KeyAgreement.PrivateKey = .init(),
        salt: Data = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    ) throws -> Data {
        guard let theirs = Data(base64url: phone.p256dh), let auth = Data(base64url: phone.auth) else { throw CryptoKitError.incorrectParameterSize }
        let myPublic = mine.publicKey.x963Representation
        let shared = try mine.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: theirs))
        let start = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: auth, sharedInfo: Data("WebPush: info\0".utf8) + theirs + myPublic, outputByteCount: 32)
        func derived(_ name: String, _ count: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: start, salt: salt, info: Data("Content-Encoding: \(name)\0".utf8), outputByteCount: count)
        }
        let nonce = try derived("nonce", 12).withUnsafeBytes { try AES.GCM.Nonce(data: $0) }
        // The 2 ends the last of the records, and there is only one.
        let box = try AES.GCM.seal(words + [2], using: derived("aes128gcm", 16), nonce: nonce)
        let recordSize: [UInt8] = [0, 0, 16, 0]
        return salt + recordSize + [UInt8(myPublic.count)] + myPublic + box.ciphertext + box.tag
    }
}

extension Data {
    /// Base64 as it stands in addresses, without the = at the end.
    init?(base64url text: String) {
        let plain = text.replacing("-", with: "+").replacing("_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.utf8.count % 4) % 4))
    }

    var base64url: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

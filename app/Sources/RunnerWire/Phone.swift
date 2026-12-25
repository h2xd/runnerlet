import Foundation

/// A phone that hears from the engine.
public struct Phone: Codable, Identifiable, Sendable, Equatable {
    public var id: Int64
    public var name: String
    public var addedAt: Date

    public init(id: Int64, name: String, addedAt: Date) { (self.id, self.name, self.addedAt) = (id, name, addedAt) }
}

public struct PhoneList: Codable, Sendable, Equatable {
    public var phones: [Phone]
    public init(phones: [Phone]) { self.phones = phones }
}

/// Lets an engine send messages to a phone, and nothing else. The page in
/// `www/public/phone/` makes it on the phone, and it comes over as a file or as text.
public struct PhonePass: Codable, Sendable, Equatable {
    /// Where that page is.
    public static let home = URL(string: "https://h2xd.github.io/runnerlet/phone/")!

    public var name: String
    /// The page that the phone has on its Home Screen.
    public var page: URL
    /// Where Apple takes the messages for this phone.
    public var endpoint: URL
    /// What only this phone can open a message with: its public key and a
    /// secret, both as base64url.
    public var p256dh: String
    public var auth: String
    /// The private key that signs the messages, as base64url. Apple takes no
    /// others for this phone.
    public var key: String

    public init(name: String, page: URL, endpoint: URL, p256dh: String, auth: String, key: String) {
        (self.name, self.page, self.endpoint, self.p256dh, self.auth, self.key) = (name, page, endpoint, p256dh, auth, key)
    }
}

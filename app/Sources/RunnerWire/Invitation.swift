import Foundation

/// Lets another Mac watch this one. It goes over as a file, for example with
/// AirDrop, and works once: the other Mac trades `key` for one of its own.
public struct Invitation: Codable, Sendable, Equatable {
    public static let fileExtension = "runnerlet"

    public var id: UUID
    /// The Mac that runs the jobs.
    public var name: String
    /// Where ssh finds it.
    public var address: String
    /// How ssh knows that it is that Mac.
    public var hostKey: SSHKey
    /// The private key that opens the door, but only to trade it.
    public var key: String
    public var expiresAt: Date

    public init(id: UUID, name: String, address: String, hostKey: SSHKey, key: String, expiresAt: Date) {
        (self.id, self.name, self.address, self.hostKey, self.key, self.expiresAt) = (id, name, address, hostKey, key, expiresAt)
    }
}

/// A public key as ssh writes it. It is one word of a known form, so it can
/// stand in the files of ssh.
public struct SSHKey: Codable, Hashable, Sendable {
    public let text: String

    /// Takes "ssh-ed25519 AAAA…", with or without a comment behind it.
    public init?(_ line: String) {
        guard let match = line.prefixMatch(of: /(ssh-ed25519 AAAA[A-Za-z0-9+\/]{64})(?:\s|$)/) else { return nil }
        text = String(match.1)
    }

    public init(from decoder: any Decoder) throws {
        let line = try decoder.singleValueContainer().decode(String.self)
        guard let key = SSHKey(line) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no ed25519 key")) }
        self = key
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// The Macs that may watch this one.
public struct GuestList: Codable, Sendable, Equatable {
    public struct Guest: Codable, Identifiable, Sendable, Equatable {
        public var id: UUID
        /// Nil for an invitation that nobody has used yet.
        public var name: String?
        /// The end of such an invitation.
        public var expiresAt: Date?

        public init(id: UUID, name: String? = nil, expiresAt: Date? = nil) { (self.id, self.name, self.expiresAt) = (id, name, expiresAt) }
    }

    public var guests: [Guest]
    /// Without Remote Login, no other Mac gets in.
    public var isRemoteLoginOn: Bool

    public init(guests: [Guest], isRemoteLoginOn: Bool) { (self.guests, self.isRemoteLoginOn) = (guests, isRemoteLoginOn) }
}

/// What the program of the engine prints when it took the key of a new guest.
public let guestIsWelcome = "runnerlet: welcome"

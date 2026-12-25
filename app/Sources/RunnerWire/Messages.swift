import Foundation

// Both sides write JSON, one message per line.

/// A line from an app.
public struct AppMessage: Codable, Sendable {
    /// The answer carries it, because answers can overtake each other.
    public var id: Int
    public var request: EngineRequest
    public init(id: Int, request: EngineRequest) { (self.id, self.request) = (id, request) }
}

/// A line from an engine. It begins with `hello`, sends an `update` at once
/// and after every change, and one `answer` or `refusal` for each request.
public enum EngineMessage<Answer: Codable & Sendable>: Codable, Sendable {
    case hello(protocol: Int)
    case update(changed: [Topic], snapshot: Snapshot)
    case answer(id: Int, Answer)
    /// The sentence says why, in words for the user.
    case refusal(id: Int, sentence: String, remedy: Remedy?)
}

/// Where the user gets on after something went wrong. The app makes a button
/// of it.
public enum Remedy: Codable, Sendable, Equatable {
    /// The engine wrote more into its log.
    case log
    /// Apple's container service is off, or its tool is not installed.
    case containers
    /// The tokens of the user on GitHub.
    case tokens
    /// A page of GitHub, like "octo-org/shop/settings/actions".
    case github(path: String)
}

/// Stands for an answer whose type is not known yet, or that nobody reads.
public struct AnyAnswer: Codable, Sendable {
    public init() {}
    public init(from decoder: any Decoder) {}
    public func encode(to encoder: any Encoder) throws {
        var nothing = encoder.singleValueContainer()
        try nothing.encodeNil()
    }
}

/// How long one line of an app may be.
public let longestRequest = 256 << 10

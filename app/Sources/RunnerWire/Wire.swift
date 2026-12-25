import Foundation

/// The version of the messages. Raise it with every change of a type in this
/// module, so that two Macs with different versions say so instead of showing
/// wrong numbers.
public let engineProtocol = 1

/// How `gh-runner bridge` says that ssh and the program work but no engine
/// runs.
public let engineGoneStatus: Int32 = 3

/// What a part of the app shows. The engine names the ones that changed.
public enum Topic: String, CaseIterable, Codable, Sendable {
    case jobs, state, samples, events, build, problems
}

/// Where the engine keeps its things.
public struct EnginePaths: Sendable {
    public let data: URL

    public init(data: URL) { self.data = data }

    /// The one engine of this Mac.
    public static let installed = EnginePaths(data: .applicationSupportDirectory.appending(path: "gh-runner", directoryHint: .isDirectory))

    /// Answers every request.
    public var socket: String { data.appending(path: "engine.sock").path }
    /// Answers only what another Mac may do.
    public var watchSocket: String { data.appending(path: "watch.sock").path }
    /// The link that ssh logins of other Macs start.
    public var link: URL { data.appending(path: "bin/gh-runner") }
    public var log: URL { data.appending(path: "gh-runner.log") }
    public var database: URL { data.appending(path: "gh-runner.db") }
    public var tokens: URL { data.appending(path: "tokens", directoryHint: .isDirectory) }
    public var lock: URL { data.appending(path: "lock") }
}

extension JSONDecoder {
    public static var engine: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

extension JSONEncoder {
    public static var engine: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }
}

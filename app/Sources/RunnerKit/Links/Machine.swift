import Foundation

/// A Mac that runs jobs, and how to reach it.
public struct Machine: Codable, Identifiable, Hashable, Sendable {
    public enum Route: Codable, Hashable, Sendable {
        case thisMac
        /// With the own ssh settings and keys of the user.
        case ssh(String)
        /// With the `WatchKey` that an invitation brought.
        case invited(String)

        public var host: String? {
            switch self {
            case .thisMac: nil
            case .ssh(let host), .invited(let host): host
            }
        }

        public var isInvited: Bool { if case .invited = self { true } else { false } }
    }

    public let id: UUID
    public var route: Route
    /// Empty means the name of the Mac itself.
    public var nickname: String
    public var inMenuBar: Bool

    public init(id: UUID = UUID(), route: Route, nickname: String = "", inMenuBar: Bool = true) {
        (self.id, self.route, self.nickname, self.inMenuBar) = (id, route, nickname, inMenuBar)
    }
}

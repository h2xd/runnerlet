import Foundation

extension Error {
    /// Like `reason`, but without the names of requests and tools, for the
    /// user. The log has the rest.
    var plainReason: String {
        switch self {
        case let error as GitHubError:
            switch error {
            case .unreachable: "GitHub does not answer"
            case .refused(let status, let message): "GitHub says no (\(status)\(message.isEmpty ? "" : ", “\(message)”"))"
            default: reason
            }
        case let error as ContainerError: if case .failed(let text) = error { "Apple’s container tool says “\(text)”" } else { reason }
        default: reason
        }
    }

    /// What went wrong, in words that can stand in a sentence for the user.
    var reason: String {
        switch self {
        case let error as GitHubError:
            switch error {
            case .tokenRefused: "GitHub refused the token"
            case .lacks(let lack): lack.sentence(about: "The token")
            case .noRepo(let name): "GitHub finds no repository \(name). Check its name, and that its token can reach it."
            case .rateLimited: "GitHub asks to wait"
            case .runIsOver: "the run has ended"
            case .refused(let status, let message): message.isEmpty ? "GitHub answered \(status)" : message
            case .unreachable(let text): text
            case .offline: "this Mac has no connection to the internet"
            }
        case let error as ContainerError:
            switch error {
            case .notInstalled: "Apple’s container tool is not installed"
            case .unreadable(let what): "nobody can read the answer to \(what)"
            case .notFound: "it does not exist"
            case .failed(let text): text
            }
        case let error as VaultError:
            switch error {
            case .missing: "it is not in the keychain"
            case .locked: "macOS keeps it back"
            case .busy: "macOS asks the user about the tokens right now"
            case .failed(let text): text
            }
        case let error as PushError:
            switch error {
            case .gone: "the phone takes no messages any more"
            case .refused(let text), .unreachable(let text): text
            }
        case let error as SQLiteError: error.description
        case is StoreError: "it is not in the database"
        case is TimedOut: "it took too long"
        case let error as Invalid: error.sentence
        default: localizedDescription
        }
    }
}

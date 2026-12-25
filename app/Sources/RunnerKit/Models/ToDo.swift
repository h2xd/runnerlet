import Foundation
import RunnerWire

/// Something that only the user can do, so that jobs go on.
public enum ToDo: Identifiable, Equatable, Sendable {
    /// The runner still lacks what a job needs.
    case setUp(Snapshot.Need)
    case solve(Problem)
    /// The version before the app left its tokens in plain files here.
    case deleteOldTokens(in: URL)

    public var id: String {
        switch self {
        case .setUp(let need): "set-up-\(need.rawValue)"
        case .solve(let problem): problem.id
        case .deleteOldTokens: "delete-old-tokens"
        }
    }

    /// Whether jobs do not start until it is done.
    public var isUrgent: Bool {
        switch self {
        case .setUp: true
        case .solve(let problem): problem.level == .error
        case .deleteOldTokens: false
        }
    }

    /// Whether all goes on without it, until the user has made up their mind.
    public var isChoice: Bool {
        if case .solve(let problem) = self { problem.kind == .repoPublic } else { false }
    }
}

extension MachineLink {
    /// What waits for the user on this Mac. Nothing is known while the link
    /// is down.
    public func toDos(_ settings: AppSettings) -> [ToDo] {
        guard isOnline, let snapshot else { return [] }
        return snapshot.toDos + (machine.route == .thisMac ? settings.oldTokens.map { [.deleteOldTokens(in: $0)] } ?? [] : [])
    }
}

extension Snapshot {
    /// The urgent ones come first, and the choices last.
    public var toDos: [ToDo] {
        let problems = problems.filter(\.kind.isForUser)
        var setUp: [ToDo] = []
        if case .needs(let need) = activity, need != .switch, !problems.contains(where: { $0.kind.solves(need) }) { setUp = [.setUp(need)] }
        let all = setUp + problems.map(ToDo.solve)
        return all.filter(\.isUrgent) + all.filter { !$0.isUrgent && !$0.isChoice } + all.filter(\.isChoice)
    }

    /// The problems that go away on their own, or that the engine solves.
    public var notices: [Problem] { problems.filter { !$0.kind.isForUser } }
}

extension Problem.Kind {
    /// Whether nobody but the user can solve it.
    public var isForUser: Bool {
        switch self {
        case .tokenRejected, .tokenExpiring, .tokenOld, .tokenLocked, .tokenMissing, .repoRefused, .repoPublic,
            .buildFailed, .imageMissing, .imageUnknown, .imageOld, .containerDown, .containerMissing, .containerUnknown, .startFailed,
            .jobsBehind, .forkInLine, .patternSlow, .workerStuck, .vmStops: true
        case .checkFailed, .githubDown, .githubWait, .offline, .other: false
        }
    }

    /// Whether it says the same as a need, but with the reason.
    fileprivate func solves(_ need: Snapshot.Need) -> Bool {
        switch need {
        case .token: [.tokenRejected, .tokenLocked, .tokenMissing].contains(self)
        case .image: [.buildFailed, .imageMissing, .imageUnknown].contains(self)
        case .repo, .switch: false
        }
    }
}

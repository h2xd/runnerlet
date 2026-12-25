import RunnerWire

/// What keeps jobs from starting. All but the first two are about one
/// repository.
enum TroubleSource: Hashable, Comparable {
    case containers, github
    case repo(Int64), image(Int64), start(Int64)
    /// A job in line that this Mac does not take.
    case rule(Int64)
    /// A job in line whose VMs keep stopping.
    case crash(Int64)

    var repoID: Int64? {
        switch self {
        case .containers, .github: nil
        case .repo(let id), .image(let id), .start(let id), .rule(let id), .crash(let id): id
        }
    }
}

/// The failures that have not ended.
struct Troubles {
    private struct Trouble {
        var problem: Problem
        var firstPoll: Int
        var lastPoll: Int
    }

    private var troubles: [TroubleSource: Trouble] = [:]
    private var poll = 0

    /// Those that lasted for more than one poll, so that one lost request
    /// alarms nobody.
    var problems: [Problem] {
        troubles.filter { $0.value.lastPoll > $0.value.firstPoll }.sorted { $0.key < $1.key }.map(\.value.problem)
    }

    /// Begins a poll and drops what no longer matters: the troubles of
    /// repositories that take no jobs now.
    mutating func beginPoll(of repos: [RepoRow]) {
        poll += 1
        let taking = Set(repos.filter(\.takesJobs).map(\.id))
        troubles = troubles.filter { source, _ in
            source == .containers || source == .github && !taking.isEmpty || source.repoID.map(taking.contains) == true
        }
    }

    mutating func failed(_ source: TroubleSource, _ problem: Problem) {
        troubles[source] = Trouble(problem: problem, firstPoll: troubles[source]?.firstPoll ?? poll, lastPoll: poll)
    }

    mutating func worked(_ source: TroubleSource) { troubles[source] = nil }

    mutating func forget(_ isOver: (TroubleSource) -> Bool) {
        troubles = troubles.filter { !isOver($0.key) }
    }
}

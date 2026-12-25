import RunnerWire

/// The running jobs for a place that has no room for all of them.
public struct RunningList: Equatable, Sendable {
    public var shown: [RunningJob]
    public var rest: [RunningJob]

    /// Shows `most` jobs, those that run out of RAM before the others. A
    /// single job more is shown, because a line that counts it is no shorter.
    public init(_ jobs: [RunningJob], most: Int) {
        guard jobs.count > most + 1 else {
            (shown, rest) = (jobs, [])
            return
        }
        let first = Set((jobs.filter(\.memWarning) + jobs.filter { !$0.memWarning }).prefix(most).map(\.id))
        (shown, rest) = (jobs.filter { first.contains($0.id) }, jobs.filter { !first.contains($0.id) })
    }

    /// "storefront 6 · api 5 · docs 3"
    public var restByRepo: String {
        Dictionary(grouping: rest) { $0.repo.isEmpty ? "others" : $0.repo.repoName }.map { ($0.key, $0.value.count) }
            .sorted { ($1.1, $0.0) < ($0.1, $1.0) }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
    }
}

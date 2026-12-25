import RunnerWire

/// The lines of the Activity page.
extension EventsPage.Event {
    /// How the job of this line went. Nil when it is about something else.
    public var jobResult: JobResult? { kind == .vm ? jobEnding?.result ?? .unknown : nil }

    /// The job of a line such as "CI of octo-org/api passed", and how it went.
    fileprivate var jobEnding: (job: Substring, result: JobResult)? {
        guard kind == .vm else { return nil }
        let endings: [(String, JobResult)] = [
            (" started", .running), (" passed", .success), (" failed", .failure), (" was stopped", .stopped),
            (" was stopped by hand", .stopped), (" was skipped", .skipped),
            // From the older runner, whose history comes along.
            (" was cancelled by hand", .stopped),
        ]
        return endings.first { text.hasSuffix($0.0) }.map { (text.dropLast($0.0.count), $0.1) }
    }
}

extension [EventsPage.Event] {
    /// Without the start of each job that has ended, because its end says all.
    /// The newest line comes first.
    public var withoutOldStarts: [EventsPage.Event] {
        var ended: [Substring: Int] = [:]
        return filter { event in
            guard let (job, result) = event.jobEnding else { return true }
            guard result == .running else { ended[job, default: 0] += 1; return true }
            guard let count = ended[job], count > 0 else { return true }
            ended[job] = count - 1
            return false
        }
    }
}

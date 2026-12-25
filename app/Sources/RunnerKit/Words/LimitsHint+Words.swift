import RunnerWire

extension LimitsHint {
    public var isUseful: Bool { memory != nil || cores != nil }

    /// What it is about. It stays the same until the limits change, so a hint
    /// that the user put away does not come back with the next job.
    public var topic: String {
        [memory.map { "memory \($0.from) \($0.isMore ? "more" : "less")" }, cores.map { "cores \($0.from) \($0.isMore ? "more" : "less")" }]
            .compactMap(\.self).joined(separator: ", ")
    }

    /// The whole hint in one line. Nil when the limits fit.
    public var title: String? {
        switch (memory, cores) {
        case (let memory?, let cores?) where memory.isMore == cores.isMore:
            memory.isMore ? "Jobs need more RAM and cores" : "\(Self.megabytes(memory.to)) and \(Format.cores(Double(cores.to))) are enough"
        case (_?, _): memoryTitle
        case (nil, _?): coresTitle
        case (nil, nil): nil
        }
    }

    public var detail: String { memory == nil && cores != nil ? coresDetail : memoryDetail }

    public var memoryTitle: String? {
        memory.map { $0.isMore ? "Jobs need more RAM" : "\(Self.megabytes($0.to)) for each job is enough" }
    }

    public var memoryDetail: String {
        memory?.isMore == true
            ? "Some of the last \(jobs) jobs filled their RAM and failed."
            : "The last \(jobs) jobs used at most \(Format.bytes(memPeakBytes))."
    }

    public var coresTitle: String? {
        cores.map { $0.isMore ? "Jobs can use more cores" : "\(Format.cores(Double($0.to))) for each job \($0.to == 1 ? "is" : "are") enough" }
    }

    public var coresDetail: String {
        cores?.isMore == true
            ? "Most of the last \(jobs) jobs used all of theirs."
            : "The last \(jobs) jobs used at most \(Format.cores((cpuPeakPercent ?? 0) / 100))."
    }

    /// "2.5 GB" for 2560
    public static func megabytes(_ count: Int) -> String { Format.bytes(Int64(count) << 20) }
}

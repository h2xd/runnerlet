import Foundation

/// Names a job for good. GitHub's own number is only known per repository.
struct JobKey: Hashable, Sendable {
    var repoID: Int64
    var githubID: Int64
}

extension JobRow {
    var key: JobKey { JobKey(repoID: repoID, githubID: githubID) }
}

/// A VM that runs a job. Its name says which one, so that the engine finds
/// its VMs again after a restart.
struct JobVM: Sendable, Equatable {
    private static let prefix = "gha-"

    var name: String
    var startedAt: Date
    /// Nil when the name does not say it.
    var job: JobKey?

    /// Nil for a VM that is not of this engine.
    init?(_ vm: VM) {
        guard Self.isName(vm.name) else { return nil }
        (name, startedAt) = (vm.name, vm.startedAt)
        let parts = name.dropFirst(Self.prefix.count).split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 3, let repoID = Int64(parts[0]), let githubID = Int64(parts[1]) {
            job = JobKey(repoID: repoID, githubID: githubID)
        }
    }

    init(for job: JobKey, startedAt: Date) {
        let random = String(UInt32.random(in: 0..<0x100_0000), radix: 16)
        name = "\(Self.prefix)\(job.repoID)-\(job.githubID)-\(String(repeating: "0", count: 6 - random.count))\(random)"
        (self.startedAt, self.job) = (startedAt, job)
    }

    static func isName(_ name: String) -> Bool { name.hasPrefix(prefix) }
}

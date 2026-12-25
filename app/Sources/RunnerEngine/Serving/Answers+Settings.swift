import Foundation
import RunnerWire

extension Answers {
    func save(_ settings: RunSettings) async throws -> Done {
        var run = settings
        run.memory = run.memory.trimmingCharacters(in: .whitespacesAndNewlines)
        if run.cpus > machine.cores { throw Refusal("This Mac has \(machine.cores) CPU cores, so a job cannot get \(run.cpus).") }
        let memory = Int(machine.memoryBytes >> 20)
        if run.memoryMB > memory { throw Refusal("This Mac has \(memory) MB of RAM, so a job cannot get \(run.memoryMB) MB.") }
        let before = try store.runSettings()
        try store.save(run)
        let after = try store.runSettings()
        note("changed the run settings")
        if (after.jobPattern, after.leavesMatches) != (before.jobPattern, before.leavesMatches) {
            let which = after.jobPattern.isEmpty ? "" : after.leavesMatches ? " but those that match “\(after.jobPattern)”" : " that match “\(after.jobPattern)”"
            note("this Mac takes \(which.isEmpty || after.leavesMatches ? "all" : "only") jobs\(which)")
        }
        await changes.publish([.state])
        return Done(message: "Saved. It counts for new jobs.")
    }

    func pause(until end: Date?, everything: Bool) async throws -> Done {
        try await scheduler.pause(until: end, everything: everything)
        await changes.publish([.state])
        return Done(message: "Paused. Running jobs go on.")
    }

    func resume() async throws -> Done {
        try await scheduler.resume()
        await changes.publish([.state])
        return Done(message: "New jobs start again.")
    }

    func save(_ rule: PauseRule) async throws -> Done {
        try await scheduler.save(rule)
        await changes.publish([.state])
        return Done(message: "Saved.")
    }

    func save(_ settings: AlertSettings) throws -> Done {
        try store.save(settings)
        return Done(message: "Saved.")
    }
}

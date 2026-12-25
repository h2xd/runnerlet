import Foundation

@testable import EngineFakes
@testable import RunnerEngine

/// Queues a made-up job now and then, and ends the ones that run.
struct Driver {
    let store: Store
    let github: DemoGitHub
    let containers: DemoContainers

    func run() async {
        var dice = Dice(UInt64(Date.now.timeIntervalSince1970))
        var number: Int64 = 90_000
        var ends: [String: Date] = [:]
        while !Task.isCancelled {
            let vms = containers.vms.now.vms
            for vm in vms {
                let end = ends[vm.name] ?? .now + dice.number(25...90)
                ends[vm.name] = end
                guard end < .now, let job = JobVM(vm)?.job else { continue }
                github.jobs.finish(job.githubID, dice.number(0...1) < 0.8 ? "success" : "failure", at: .now)
                containers.vms.end(vm.name)
            }
            if vms.count < 3, dice.number(0...1) < 0.3, let repo = try? store.repos().filter(\.takesJobs).randomElement(using: &dice) {
                number += 1
                let workflow = dice.pick(Seed.workflows)
                github.jobs.queue(
                    number, in: repo.fullName, workflow: workflow, name: Seed.jobs[workflow]!, branch: dice.pick(Seed.branches), labels: [repo.label])
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

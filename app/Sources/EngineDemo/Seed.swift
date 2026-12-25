import Foundation
import RunnerWire

@testable import EngineFakes
@testable import RunnerEngine

/// The settings and the history of a scene.
struct Seed {
    static let workflows = ["CI", "End-to-end", "Release", "Lint", "Nightly"]
    /// The job that each of them has.
    static let jobs = ["CI": "test", "End-to-end": "e2e (chromium)", "Release": "publish", "Lint": "eslint", "Nightly": "full-suite"]
    static let branches = ["main", "feat/checkout", "fix/login-loop", "renovate/bun", "docs/faq"]
    private static let history: Duration = .days(14)
    /// Jobs in this last stretch all passed, so the demo opens on a good day.
    private static let goodSpell: Duration = .hours(6)
    private static let runnerVersion = "2.338.2"

    private struct Life {
        var vm: String
        var start: Date
        var end: Date
        /// The job and how it ended. Nil while it runs.
        var result: (job: JobRow.ID, conclusion: Conclusion)?
    }

    private let scene: Scene
    private let store: Store
    private let vault: FakeVault
    private let github: DemoGitHub
    private let containers: DemoContainers
    private let now = Date.now
    private var dice = Dice(4)
    /// The events, which go into the store in the order of their time.
    private var events: [(at: Date, kind: EventKind, text: String)] = []

    init(_ scene: Scene, _ store: Store, _ vault: FakeVault, _ github: DemoGitHub, _ containers: DemoContainers) {
        (self.scene, self.store, self.vault, self.github, self.containers) = (scene, store, vault, github, containers)
    }

    mutating func plant() throws {
        switch scene {
        case .empty: return
        case .new: try setUpOnly()
        case .broken: try setUpBadly()
        case .live, .tour, .many, .calm, .paused, .picky, .attention, .down: try setUpWell()
        }
        for event in events.sorted(by: { $0.at < $1.at }) { try store.addEvent(event.kind, event.text, at: event.at) }
        try store.endRun(try store.startRun(at: now - .days(9)), at: now - .minutes(2))
        try putBuiltImagesOnTheMac()
    }

    private mutating func setUpOnly() throws {
        let token = try addToken("work-laptop", DemoGitHub.secret(expiresIn: 80))
        try build(try store.images()[0], ago: .hours(50))
        try addRepo("octo-org/storefront", token: token, image: "ubuntu")
    }

    private mutating func setUpWell() throws {
        try addImages()
        // An image from more than a week ago is built again when no job runs.
        let python = scene == .live ? 8 : 6
        for (name, ago) in [("ubuntu", 9 * 24), ("node", 8 * 24), ("python", python * 24), ("ubuntu", 2 * 24), ("node", 26)] {
            try build(try image(name), ago: .hours(ago))
        }
        let own = try addToken("storefront", DemoGitHub.secret(expiresIn: scene == .attention ? 5 : 48))
        let shared = try addToken("octo-org", DemoGitHub.secret(expiresIn: 80))
        try store.save(scene.limits)
        if scene == .live { try store.addPhone(FakePhone().pass, at: .now - .days(9)) }
        try addRepo("octo-org/storefront", token: own, image: "node")
        try addRepo("octo-org/api", token: shared, image: "ubuntu", drainMinutes: 90)
        try addRepo("octo-org/mobile-app", token: shared, image: "node", drainMinutes: 360)
        try addRepo("octo-org/playground", token: nil, image: "ubuntu", enabled: false)
        try addRepo("octo-org/docs", token: shared, image: "python", drainMinutes: 30)
        if scene == .attention { try addRepo(DemoGitHub.publicRepo, token: shared, image: "node") }
        try addHistory(running: [.live, .tour, .many, .paused].contains(scene))
        if scene == .paused {
            try store.save(
                PausePlan(choice: .paused(until: now + .hours(1), everything: false), rule: PauseRule(usesHours: true, pattern: "nightly|e2e")))
            queue([("storefront", "End-to-end", "main"), ("api", "CI", "fix/login-loop"), ("mobile-app", "Nightly", "main")])
        }
        if scene == .picky { queue([("api", "Nightly", "main"), ("api", "End-to-end", "main")]) }
    }

    private func queue(_ jobs: [(repo: String, workflow: String, branch: String)]) {
        for (id, job) in jobs.enumerated() {
            github.jobs.queue(
                Int64(id + 1), in: "octo-org/\(job.repo)", workflow: job.workflow, name: Self.jobs[job.workflow]!, branch: job.branch, labels: ["mac-mini"])
        }
    }

    private mutating func setUpBadly() throws {
        try addImages()
        try build(try image("node"), ago: .hours(33 * 24 + 4))
        try build(try image("ubuntu"), ago: .days(5))
        try build(try image("node"), ago: .days(2), failed: true)
        let soon = try addToken("work-laptop", DemoGitHub.secret(expiresIn: 5))
        let good = try addToken("main-fine-grained", DemoGitHub.secret(expiresIn: 80))
        let refused = try addToken("old-classic", DemoGitHub.refusedSecret)
        let locked = try addToken("release-bot", DemoGitHub.secret(expiresIn: 60))
        if let key = try store.token(locked).vaultKey { vault.change { $0.items[key]?.isLocked = true } }
        try addRepo(DemoGitHub.missingRepo, token: soon, image: "node")
        try addRepo("octo-org/api", token: good, image: "ubuntu")
        try addRepo(
            "acme-research-laboratories/an-extremely-long-repository-name-for-testing-truncation", token: refused, image: "node",
            label: "mac-mini-arm64")
        try addRepo("octo-org/docs", token: good, image: "python")
        try addRepo("octo-org/mobile-app", token: good, image: "ubuntu")
        try addRepo(DemoGitHub.publicRepo, token: soon, image: "ubuntu")
        try addRepo("octo-org/release-tools", token: locked, image: "ubuntu")
        try addHistory(running: false)
        github.jobs.queue(1, in: "octo-org/api", labels: ["mac-mini-java"])
        github.jobs.queue(2, in: "octo-org/docs", labels: ["mac-mini"])
        github.jobs.queue(3, in: "octo-org/mobile-app", labels: ["mac-mini"])
    }

    // MARK: Parts

    private func addToken(_ name: String, _ secret: String) throws -> Int64 {
        let id = try store.addToken(name: name, at: now - .days(30))
        try vault.keep(secret, for: id, in: store)
        return id
    }

    private func image(_ name: String) throws -> ImageRow { try store.images().first { $0.name == name }! }

    private func addImages() throws {
        for recipe in [
            ImageRecipe(name: "node", baseImage: "node:24-bookworm", extraPackages: ["build-essential", "zip"]),
            ImageRecipe(name: "python", baseImage: "python:3.14-bookworm", runnerVersion: Self.runnerVersion),
        ] { _ = try store.addImage(recipe, at: now - .days(90)) }
    }

    private mutating func addRepo(
        _ fullName: String, token: Int64?, image name: String, label: String = "mac-mini", drainMinutes: Int = 60, enabled: Bool = true
    ) throws {
        let parts = fullName.split(separator: "/").map(String.init)
        _ = try store.addRepo(
            RepoSettings(
                owner: parts[0], name: parts[1], label: label, tokenId: token ?? 0, imageId: try image(name).id,
                drainMinutes: drainMinutes, enabled: enabled),
            at: now - .days(30))
        events.append((now - .days(30), .setup, "added repository \(fullName)"))
    }

    private mutating func build(_ image: ImageRow, ago: Duration, failed: Bool = false) throws {
        let (start, end) = (now - ago, now - ago + .minutes(4))
        let id = try store.startBuild(of: image, at: start)
        try store.noteRunnerVersion(Self.runnerVersion, ofBuild: id)
        let log = "#1 [1/2] FROM \(image.recipe.baseImage)\n#2 [2/2] RUN apt-get update\n"
        if failed {
            let why = "container build exited with 100"
            try store.finishBuild(id, at: end, .failed, log: log + "E: Unable to locate package zipp\nbuild failed: \(why)\n")
            events.append((end, .buildFailed, "the automatic build of the image “\(image.name)” failed: \(why)"))
        } else {
            try store.finishBuild(id, at: end, .ok, digest: "sha256:\(String(repeating: "3f1c9a7e", count: 8))", log: log + "build ok\n")
            events.append((end, .imageUpdated, "the image “\(image.name)” updated itself, with runner \(Self.runnerVersion)"))
        }
    }

    private func putBuiltImagesOnTheMac() throws {
        for image in try store.images() {
            guard let builtAt = try store.lastGoodBuild(of: image.id)?.finishedAt else { continue }
            containers.vms.change { $0.images.append(BuiltImage(tag: image.tag, digest: "sha256:3f1c9a7e", createdAt: builtAt)) }
        }
    }

    // MARK: History

    /// Jobs one after the other and at times two at once, fewer of them in the
    /// night and at the weekend, and what they used.
    private mutating func addHistory(running: Bool) throws {
        let repos = try store.repos().prefix(3)
        let images = try store.images()
        let calendar = Calendar.current
        var lives: [Life] = []
        var number: Int64 = 52_000
        var start = now - Self.history
        while start < now - .minutes(35) {
            let quiet = calendar.isDateInWeekend(start) || !(8..<20).contains(calendar.component(.hour, from: start))
            let first = try addJob(number, of: dice.pick(Array(repos)), images, at: start)
            lives.append(first)
            if dice.number(0...1) < 0.3 {
                lives.append(try addJob(number + 1, of: dice.pick(Array(repos)), images, at: start + .minutes(3)))
            }
            number += 2
            start = first.end + dice.number(8...80) * 60 * (quiet ? 3 : 1)
        }
        if running {
            lives.append(try addRunningJob(132_847_879_415, run: 19_346_870_001, of: repos[0], "CI", "feat/checkout", images, ago: .minutes(23)))
            lives.append(try addRunningJob(132_847_880_212, run: 19_346_870_044, of: repos[2], "End-to-end", "main", images, ago: .minutes(6)))
        }
        if scene == .many {
            for number in 0..<18 {
                let repo = repos[number % 3]
                lives.append(
                    try addRunningJob(
                        132_847_900_000 + Int64(number), run: 19_346_880_000 + Int64(number), of: repo, dice.pick(Self.workflows),
                        dice.pick(Self.branches), images, ago: .seconds(40 + number * 53)))
            }
        }
        try addReadings(of: lives)
        try noteUsage(of: lives)
    }

    /// The jobs before the last day have no readings left but their highest.
    private func noteUsage(of lives: [Life]) throws {
        for life in lives {
            guard let result = life.result else { continue }
            if life.end < now - .days(1) {
                let load = Load(of: life.vm, scene.limits)
                let ages = stride(from: 30, to: life.end.timeIntervalSince(life.start), by: 10)
                try store.addSamples(
                    host: nil,
                    vms: [VMSample(
                        at: life.end, vm: life.vm, memUsedBytes: ages.map(load.memUsedBytes).max() ?? 0, memLimitBytes: load.memLimitBytes,
                        cpuPercent: ages.map(load.cpuPercent).max())])
            }
            try store.correctJob(result.job, endedAt: life.end, result.conclusion)
        }
    }

    private mutating func addJob(_ number: Int64, of repo: RepoRow, _ images: [ImageRow], at start: Date) throws -> Life {
        let image = dice.number(0...1) < 0.15 ? "ubuntu" : images.first { $0.id == repo.imageID }!.name
        var life = Life(vm: "gha-\(repo.id)-\(number)-a1b2c3", start: start, end: start + dice.number(3...26) * 60)
        let workflow = dice.pick(Self.workflows)
        let id = try store.startJob(
            NewJob(
                githubID: number, repoID: repo.id, runID: number / 2, workflow: workflow, name: Self.jobs[workflow]!, branch: dice.pick(Self.branches), vm: life.vm,
                image: image, cores: scene.limits.cpus),
            at: start)
        let luck = dice.number(0...1)
        let (conclusion, how): (Conclusion, String) = switch start > now - Self.goodSpell ? 0 : luck {
        case ..<0.84: ("success", "passed")
        case ..<0.93: ("failure", "failed")
        case ..<0.97: ("cancelled", "was stopped")
        default: ("skipped", "was skipped")
        }
        life.result = (id, conclusion)
        try store.finishJob(id, at: life.end, conclusion)
        events.append((start, .vm, "\(workflow) of \(repo.fullName) started"))
        events.append((life.end, .vm, "\(workflow) of \(repo.fullName) \(how)"))
        return life
    }

    private func addRunningJob(
        _ id: Int64, run: Int64, of repo: RepoRow, _ workflow: String, _ branch: String, _ images: [ImageRow], ago: Duration
    ) throws -> Life {
        let vm = VM(name: "gha-\(repo.id)-\(id)-a1b2c3", startedAt: now - ago)
        let image = images.first { $0.id == repo.imageID }!.name
        _ = try store.startJob(
            NewJob(
                githubID: id, repoID: repo.id, runID: run, workflow: workflow, name: Self.jobs[workflow]!, branch: branch, vm: vm.name, image: image,
                cores: scene.limits.cpus),
            at: vm.startedAt)
        containers.vms.change { $0.vms.append(vm) }
        return Life(vm: vm.name, start: vm.startedAt, end: .distantFuture)
    }

    /// The last 24 hours, with two spells in which RAM ran short.
    private func addReadings(of lives: [Life]) throws {
        var at = now - .days(1)
        let recent = lives.filter { $0.end > at }
        while at < now {
            let running = recent.filter { $0.start <= at && at < $0.end }
            let samples = running.map { life in
                let (load, age) = (Load(of: life.vm, scene.limits), at.timeIntervalSince(life.start))
                // The first reading of a VM has no earlier one to compare with.
                return VMSample(
                    at: at, vm: life.vm, memUsedBytes: load.memUsedBytes(age: age), memLimitBytes: load.memLimitBytes,
                    cpuPercent: age < 30 ? nil : load.cpuPercent(age: age))
            }
            let mac = MacLoad(jobsCPU: samples.reduce(0) { $0 + ($1.cpuPercent ?? 0) }, vms: running.count)
            let hoursAgo = now.timeIntervalSince(at) / 3600
            let (pressure, free): (Pressure, Double) = switch hoursAgo {
            case 6...6.5: (.critical, 8)
            case 15...16: (.warn, 18)
            default: (.normal, mac.freePercent(at: at))
            }
            try store.addSamples(
                host: HostSample(
                    at: at, pressure: pressure, freePercent: free, swapUsedBytes: 0, runningVMs: running.count, cpuPercent: mac.cpuPercent(at: at)),
                vms: samples)
            at += hoursAgo < 0.5 ? 10 : 30
        }
    }
}

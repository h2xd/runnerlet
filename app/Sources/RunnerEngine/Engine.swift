import Foundation
import RunnerWire

/// All parts of the engine around one data folder.
struct Engine: Sendable {
    private static let keepsReadings: Duration = .days(30)
    /// Of jobs and events.
    private static let keepsHistory: Duration = .days(365)

    private let store: Store
    private let checks: TokenChecks
    private let clock: any EngineClock
    private let version: String
    private let scheduler: Scheduler
    private let images: ImageBuilder
    private let alerts: AlertCenter
    private let sampler: Sampler
    private let server: Server

    /// The caller holds the lock of the data folder.
    init(
        paths: EnginePaths, store: Store, vault: any Vault, version: String, machine: MachineInfo, github: any GitHub,
        containers: any Containers, mac: any MacCounters, notifier: any Notifier, guests: Guests,
        clock: any EngineClock = SystemClock()
    ) {
        (self.store, self.clock, self.version) = (store, clock, version)
        let secrets = Secrets(store: store, vault: vault, clock: clock)
        checks = TokenChecks(store: store, secrets: secrets, github: github, clock: clock)
        scheduler = Scheduler(store: store, secrets: secrets, checks: checks, github: github, containers: containers, clock: clock)
        images = ImageBuilder(store: store, scheduler: scheduler, github: github, containers: containers, clock: clock, folder: paths.data)
        let phones = PhoneBook(store: store, notifier: notifier, clock: clock, machine: machine.name)
        alerts = AlertCenter(store: store, secrets: secrets, checks: checks, images: images, phones: phones, clock: clock)
        sampler = Sampler(store: store, containers: containers, mac: mac, clock: clock)
        let changes = Changes(store: store, scheduler: scheduler, images: images, alerts: alerts, clock: clock)
        server = Server(
            paths: paths,
            answers: Answers(
                store: store, secrets: secrets, checks: checks, scheduler: scheduler, images: images, phones: phones, changes: changes,
                guests: guests, clock: clock, machine: machine),
            snapshots: SnapshotMaker(
                store: store, scheduler: scheduler, images: images, alerts: alerts, clock: clock, version: version, machine: machine))
    }

    /// Runs jobs and answers the apps. After the first of `stops` it takes no
    /// more jobs and returns when the running ones are done. After the second
    /// one it does not wait for them. It throws when an app cannot reach it.
    func run(until stops: AsyncStream<Void>) async throws {
        struct Stopped: Error {}
        let run = try store.startRun(at: clock.now)
        try store.addEvent(.lifecycle, "started \(version)", at: clock.now)
        defer { try? store.endRun(run, at: clock.now) }
        do {
            try await withThrowingDiscardingTaskGroup { group in
                group.addTask { try await server.run() }
                group.addTask { await scheduler.wakeContainers() }
                group.addTask { await scheduler.run() }
                group.addTask { await checks.run() }
                group.addTask { await images.run() }
                group.addTask { await alerts.run() }
                group.addTask { await sampler.run() }
                group.addTask { await forgetHourly() }
                group.addTask {
                    guard await next(of: stops) else { return }
                    await drain(orUntil: stops)
                    try store.addEvent(.lifecycle, "stopped", at: clock.now)
                    throw Stopped()
                }
            }
        } catch is Stopped {}
    }

    private func drain(orUntil stops: AsyncStream<Void>) async {
        Log.info("stopping")
        let drain = Task { await scheduler.drain() }
        let hurry = Task {
            guard await next(of: stops) else { return }
            Log.warning("stopping without waiting for the jobs")
            drain.cancel()
        }
        await drain.value
        hurry.cancel()
    }

    /// Waits for the next stop. False when the task is cancelled.
    private func next(of stops: AsyncStream<Void>) async -> Bool {
        for await _ in stops { return true }
        return false
    }

    private func forgetHourly() async {
        while !Task.isCancelled {
            do {
                try store.forgetSamples(before: clock.now - Self.keepsReadings)
                try store.forgetJobs(before: clock.now - Self.keepsHistory)
                try store.forgetEvents(before: clock.now - Self.keepsHistory)
            } catch {
                Log.warning("forget old rows: \(error.reason)")
            }
            try? await clock.sleep(for: .hours(1))
        }
    }
}

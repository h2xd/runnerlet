import Foundation
import RunnerWire

/// What is on the Mac of an image, and how its last build went.
struct ImageState: Sendable, Equatable, Identifiable {
    var id: ImageRow.ID
    /// Whether it is on the Mac. Jobs can start from it.
    var built: Bool
    var builtAt: Date?
    /// Whether the recipe is newer than what is built.
    var changed: Bool
    var building: Bool
    var lastBuildID: Build.ID?
    var lastFailed: Bool
}

enum BuildError: Error {
    /// One image is built at a time.
    case alreadyBuilding
}

/// Builds the images that jobs start from, one at a time. No job starts
/// during a build.
actor ImageBuilder {
    private static let logCap = 1 << 20
    private static let logSaveInterval: Duration = .seconds(2)
    private static let rebuildAge: Duration = .days(7)
    private static let dueCheckInterval: Duration = .minutes(5)
    private static let retryRest: Duration = .days(1)
    private static let builderStopLimit: Duration = .minutes(2)
    /// Far more than a build takes. Jobs wait while one runs.
    private static let buildLimit: Duration = .minutes(60)
    /// The app asks for the states every few seconds, and each look at what is
    /// built starts a process.
    private static let imageListAge: Duration = .minutes(1)
    /// The tool can take long to say that it does not answer.
    private static let failureAge: Duration = .seconds(15)
    private static let missingKey = "imagebuild.image-missing-event:"

    private enum Trigger: String { case manual, automatic }

    private struct Running {
        var image: ImageRow.ID
        var build: Build.ID
        var log: BuildLogBuffer
        var task: Task<Void, Never>
    }

    /// An image with its state, and when it is built again on its own. Nil for
    /// one that is not built: that one waits for the user.
    private struct Look {
        var image: ImageRow
        var state: ImageState
        var dueAt: Date?
    }

    private let store: Store
    private let scheduler: Scheduler
    private let github: any GitHub
    private let containers: any Containers
    private let clock: any EngineClock
    private let folder: URL
    /// The pages of the app wait for the list of the images.
    private let listLimit: Duration

    private var running: Running?
    private var stopping = false
    private var stoppedByUser: Build.ID?
    private var closedCrashedBuilds = false
    /// The images on the Mac by tag, and when they were listed.
    private var listed: (at: Date, images: Result<[String: BuiltImage], any Error>)?
    /// Counts the changes to the images, so that a list from before one is not
    /// kept.
    private var imageChanges = 0

    init(
        store: Store, scheduler: Scheduler, github: any GitHub, containers: any Containers, clock: any EngineClock, folder: URL,
        listLimit: Duration = .seconds(5)
    ) {
        (self.store, self.scheduler, self.github, self.containers, self.clock) = (store, scheduler, github, containers, clock)
        self.listLimit = listLimit
        self.folder = folder.appending(path: "build", directoryHint: .isDirectory)
    }

    /// Rebuilds old and changed images on its own until the task is
    /// cancelled. A build that runs then is stopped.
    func run() async {
        do {
            try closeCrashedBuilds()
        } catch {
            Log.error("close interrupted builds: \(error.reason)")
        }
        while !Task.isCancelled {
            await buildDueImage()
            try? await clock.sleep(for: Self.dueCheckInterval)
        }
        stopping = true
        running?.task.cancel()
        await running?.task.value
    }

    /// The oldest image first.
    func states() async throws -> [ImageState] { try await look().map(\.state) }

    /// The same without what is on the Mac, for when the container tool does
    /// not answer.
    func statesInHistory() throws -> [ImageState] { try store.images().map(history) }

    /// Whether a build runs.
    var isBuilding: Bool { running != nil }

    /// Starts a build and returns while it runs. It does not wait for the VMs
    /// that run.
    func startBuild(of id: ImageRow.ID) async throws -> Build.ID { try begin(id, .manual).build }

    /// Ends the build that runs, and returns when it is over.
    func stopBuild() async {
        guard let running else { return }
        stoppedByUser = running.build
        running.task.cancel()
        await running.task.value
    }

    /// The log so far.
    func log(of id: Build.ID) throws -> (text: String, done: Bool) {
        if let running, running.build == id { return (running.log.text, false) }
        return try store.buildLog(id)
    }

    /// Deletes an image with its builds and what was built. No repository may
    /// have it.
    func delete(_ id: ImageRow.ID) async throws {
        var onMac: [String: BuiltImage] = [:]
        do {
            onMac = try await imagesOnMac()
        } catch {
            Log.warning("look for the built image: \(error.reason)")
        }
        guard running?.image != id else { throw BuildError.alreadyBuilding }
        let image = try store.image(id)
        // The image is forgotten first: a tag that stays behind costs room on
        // the disk, an image without its tag costs a job.
        try store.deleteImage(id)
        guard onMac[image.tag] != nil else { return }
        do {
            try await containers.deleteImage(image.tag)
        } catch {
            Log.warning("delete the built image \(image.tag): \(error.reason)")
        }
        forgetImageList()
    }

    /// Starts the first automatic build that is due, when no build and no VM
    /// runs, and returns when it is over. An image that was never built waits
    /// for the user; when a repository needs it, that is noted once.
    func buildDueImage() async {
        let looks: [Look]
        do {
            looks = try await look()
        } catch {
            Log.warning("check for due builds: \(error.reason)")
            return
        }
        do {
            try noteMissing(looks)
        } catch {
            Log.warning("note a missing image: \(error.reason)")
        }
        guard running == nil, let due = looks.first(where: { $0.dueAt.map { $0 <= clock.now } == true }) else { return }
        // Paused before asking, so that no job can slip in between.
        await scheduler.withoutStarts {
            guard await self.scheduler.isIdle() else { return }
            await self.buildAndWait(due.image)
        }
    }

    private func buildAndWait(_ image: ImageRow) async {
        guard !Task.isCancelled else { return }
        do {
            let task = try begin(image.id, .automatic).task
            await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        } catch BuildError.alreadyBuilding {
        } catch {
            Log.warning("automatic build of the image \(image.name): \(error.reason)")
        }
    }

    private func look() async throws -> [Look] {
        let onMac = try await imagesOnMac()
        return try store.images().map { image in
            var state = try history(of: image)
            guard let found = onMac[image.tag] else { return Look(image: image, state: state) }
            // An image from before the history only has its own date.
            let good = try store.lastGoodBuild(of: image.id)
            let builtAt = good?.finishedAt ?? found.createdAt
            (state.built, state.builtAt, state.changed) = (true, builtAt, image.changedAt > good?.startedAt ?? found.createdAt)
            var dueAt = state.changed ? image.changedAt : builtAt + Self.rebuildAge
            if let last = try store.lastBuild(of: image.id), last.status != .ok, image.changedAt <= last.startedAt { dueAt = max(dueAt, last.startedAt + Self.retryRest) }
            return Look(image: image, state: state, dueAt: dueAt)
        }
    }

    private func history(of image: ImageRow) throws -> ImageState {
        let last = try store.lastBuild(of: image.id)
        return ImageState(
            id: image.id, built: false, changed: false, building: running?.image == image.id, lastBuildID: last?.id,
            lastFailed: last?.status == .failed)
    }

    private func noteMissing(_ looks: [Look]) throws {
        let repos = try store.repos()
        for look in looks {
            var alert = try store.alertState(Self.missingKey + String(look.image.id))
            let missing = !look.state.built && repos.contains { $0.enabled && $0.imageID == look.image.id }
            guard alert.active != missing else { continue }
            if missing {
                try store.addEvent(.setup, "the image “\(look.image.name)” is missing, build it under Runner Images", at: clock.now)
                alert.lastSentAt = clock.now
            }
            alert.active = missing
            try store.save(alert)
        }
    }

    private func imagesOnMac() async throws -> [String: BuiltImage] {
        if let listed, clock.now.since(listed.at) < ((try? listed.images.get()) == nil ? Self.failureAge : Self.imageListAge) {
            return try listed.images.get()
        }
        let changes = imageChanges
        let found: Result<[String: BuiltImage], any Error>
        do {
            let list = try await withTimeout(listLimit) { [containers] in try await containers.images() }
            found = .success(Dictionary(list.map { ($0.tag, $0) }, uniquingKeysWith: { first, _ in first }))
        } catch is TimedOut {
            found = .failure(ContainerError.failed("container image gave no answer in \(Int(listLimit.seconds)) seconds"))
        } catch {
            try Task.checkCancellation()
            found = .failure(error)
        }
        if changes == imageChanges { listed = (clock.now, found) }
        return try found.get()
    }

    private func forgetImageList() {
        listed = nil
        imageChanges += 1
    }

    private func closeCrashedBuilds() throws {
        guard !closedCrashedBuilds else { return }
        try store.failOpenBuilds(at: clock.now, note: "\n[the app stopped during this build]\n")
        closedCrashedBuilds = true
    }

    /// Writes the row of a build and starts it. Nothing here suspends, so only
    /// one build can get through.
    private func begin(_ id: ImageRow.ID, _ trigger: Trigger) throws -> Running {
        guard running == nil else { throw BuildError.alreadyBuilding }
        guard !stopping else { throw Invalid("The runner is stopping.") }
        var saved = try store.image(id)
        saved.recipe = try saved.recipe.checked()
        let image = saved
        try closeCrashedBuilds()
        let build = try store.startBuild(of: image, at: clock.now)
        let log = BuildLogBuffer(cap: Self.logCap, every: Self.logSaveInterval, clock: clock) { [store] text in
            do {
                try store.saveLog(text, ofBuild: build)
            } catch {
                Log.warning("save the log of build \(build): \(error.reason)")
            }
        }
        let task = Task {
            await scheduler.withoutStarts { await self.perform(build, of: image, trigger, log) }
            // After the pause, so that who sees the build end also sees that
            // jobs may start again.
            running = nil
        }
        let started = Running(image: id, build: build, log: log, task: task)
        running = started
        return started
    }

    private func perform(_ build: Build.ID, of image: ImageRow, _ trigger: Trigger, _ log: BuildLogBuffer) async {
        log.line("\(trigger.rawValue) build of the image \(image.name) from \(image.recipe.baseImage)")
        var version = image.recipe.runnerVersion
        var failure: String?
        do {
            if version.isEmpty { version = try await newestRunnerVersion(for: image, build: build) }
            log.line("runner version \(version)")
            let spec = try spec(for: image, runnerVersion: version)
            try await withTimeout(Self.buildLimit) { [containers] in try await containers.build(spec) { log.append($0) } }
        } catch is TimedOut {
            failure = "it took longer than an hour"
        } catch {
            failure = !Task.isCancelled ? error.reason : stoppedByUser == build ? "someone stopped it" : "the runner stopped"
        }

        await stopBuilder(log)
        forgetImageList()
        var digest = ""
        if failure == nil {
            // Its own task, because this one may be cancelled by now.
            do {
                let found = try await Task { try await imagesOnMac() }.value[image.tag]
                if let found { digest = found.digest } else { failure = "the build ended but \(image.tag) is not there" }
            } catch {
                failure = "the build ended but \(image.tag) is not there: \(error.reason)"
            }
        }
        log.line(failure.map { "build ended: \($0)" } ?? "build ok: \(digest)")

        let isStopped = failure != nil && stoppedByUser == build
        do {
            try store.finishBuild(build, at: clock.now, failure == nil ? .ok : isStopped ? .stopped : .failed, digest: digest, log: log.close())
            if isStopped {
                try store.addEvent(.setup, "someone stopped the build of the image “\(image.name)”", at: clock.now)
            } else if let failure {
                Log.warning("build \(build) of the image \(image.name) failed: \(failure)")
                let build = trigger == .automatic ? "automatic build" : "build"
                let text = "the \(build) of the image “\(image.name)” failed: \(shortened(failure))"
                try store.addEvent(.buildFailed, text, at: clock.now)
            } else {
                Log.info("built the image \(image.name), runner \(version), \(digest)")
                let how = trigger == .automatic ? "updated itself" : "is built"
                try store.addEvent(.imageUpdated, "the image “\(image.name)” \(how), with runner \(version)", at: clock.now)
            }
        } catch {
            Log.error("save the end of build \(build): \(error.reason)")
        }
    }

    private func newestRunnerVersion(for image: ImageRow, build: Build.ID) async throws -> String {
        let answer: String
        do {
            answer = try await github.latestRunnerVersion()
        } catch {
            throw ContainerError.failed("latest runner version: \(error.reason)")
        }
        // It ends up in a shell command, so it gets the same check as the recipe.
        var recipe = image.recipe
        recipe.runnerVersion = answer
        guard let version = try? recipe.checked().runnerVersion, !version.isEmpty else {
            throw ContainerError.failed("GitHub sent an odd runner version “\(answer.prefix(40))”")
        }
        try store.noteRunnerVersion(version, ofBuild: build)
        return version
    }

    private func spec(for image: ImageRow, runnerVersion: String) throws -> BuildSpec {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let dockerfile = folder.appending(path: "Dockerfile").path
        guard files.createFile(atPath: dockerfile, contents: Data(PackageResources.Dockerfile), attributes: [.posixPermissions: 0o600]) else {
            throw ContainerError.failed("the Dockerfile cannot be written to \(dockerfile)")
        }
        return BuildSpec(
            folder: folder, tag: image.tag, baseImage: image.recipe.baseImage, runnerVersion: runnerVersion,
            extraPackages: image.recipe.extraPackages)
    }

    /// The builder VM holds RAM until it is stopped, so this also runs after a
    /// failure and when the build is cancelled.
    private func stopBuilder(_ log: BuildLogBuffer) async {
        let stop = Task { [containers] in try await withTimeout(Self.builderStopLimit) { try await containers.stopBuilder() } }
        do {
            try await stop.value
        } catch ContainerError.notFound {
        } catch {
            log.line("builder stop: \(error.reason)")
            Log.warning("builder stop: \(error.reason)")
        }
    }

    private func shortened(_ reason: String) -> String {
        let line = reason.prefix { !$0.isNewline }
        return line.count > 200 ? "\(line.prefix(200))…" : String(line)
    }
}

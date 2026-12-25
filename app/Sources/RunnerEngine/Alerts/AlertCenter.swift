import Foundation
import RunnerWire

/// Watches for problems that a person has to solve, and sends a push message
/// for each one. A job that fails sends nothing.
actor AlertCenter {
    private static let eventPoll: Duration = .seconds(15)
    /// Event polls per check of the rules, so once a minute.
    private static let pollsPerCheck = 4
    private static let resendAfter: Duration = .days(1)
    /// For what the user may live with.
    private static let calmResendAfter: Duration = .days(7)
    /// An older event sends nothing, for example the stop of a run long ago.
    private static let staleEvent: Duration = .hours(1)
    private static let finalLimit: Duration = .seconds(5)
    private static let eventBatch = 100

    private static let tokenWarnAhead: Duration = .days(14)
    /// For a token without an expiry date.
    private static let tokenOldAfter: Duration = .days(90)
    private static let imageOldAfter: Duration = .days(30)

    // The Mac is short of RAM when every reading of the window is warn or
    // critical. The rules go by time and not only by a count, because readings
    // come more often while jobs run.
    private static let pressureWindow: Duration = .minutes(5)
    private static let pressureSpan: Duration = .minutes(4)
    private static let pressureReadings = 4

    // A worker is stuck when every reading of the window is near its memory
    // limit with a busy CPU. A VM at its limit thrashes and freezes. One that
    // only filled its memory with file cache stays quiet.
    private static let stuckWindow: Duration = .seconds(150)
    private static let stuckSpan: Duration = .seconds(90)
    private static let stuckReadings = 4
    private static let stuckRatio = 0.95
    /// In percent of one core.
    private static let stuckCPU = 90.0

    /// The keys in the database that end with their problem.
    private static let rulePrefix = "rule:"

    /// What the user can turn off.
    private enum Category {
        case setup, vm, lifecycle, image, pressure

        /// No settings mean that nobody listens.
        func isWanted(_ settings: AlertSettings?) -> Bool {
            guard let settings else { return false }
            return switch self {
            case .setup: settings.setupProblems
            case .vm: settings.vmTrouble
            case .lifecycle: settings.lifecycle
            case .image: settings.imageUpdated
            case .pressure: settings.pressure
            }
        }
    }

    /// A condition that holds now.
    private struct Finding {
        var key: String
        var category: Category
        /// What the app shows. Nil when it only sends a message.
        var problem: Problem?
        var message: PushMessage
        var resendAfter: Duration

        init(
            _ key: String, _ category: Category, _ title: String, _ problem: Problem, _ priority: PushMessage.Priority = .high,
            resendAfter: Duration = AlertCenter.resendAfter
        ) {
            (self.key, self.category, self.problem, self.resendAfter) = (AlertCenter.rulePrefix + key, category, problem, resendAfter)
            message = PushMessage(title: title, body: problem.text, priority: priority)
        }

        /// One that the app says in its own way.
        func unshown() -> Finding {
            var finding = self
            finding.problem = nil
            return finding
        }
    }

    private let store: Store
    private let secrets: Secrets
    private let checks: TokenChecks
    private let images: ImageBuilder
    private let phones: PhoneBook
    private let clock: any EngineClock
    private let timeZone: TimeZone

    init(
        store: Store, secrets: Secrets, checks: TokenChecks, images: ImageBuilder, phones: PhoneBook, clock: any EngineClock,
        timeZone: TimeZone = .autoupdatingCurrent
    ) {
        (self.store, self.secrets, self.checks, self.images) = (store, secrets, checks, images)
        (self.phones, self.clock, self.timeZone) = (phones, clock, timeZone)
    }

    /// Sends messages until the task is cancelled, and then those that still
    /// wait.
    func run() async {
        var polls = 0
        while !Task.isCancelled {
            await logged("alert events") { try await pollEvents() }
            if polls % Self.pollsPerCheck == 0 { await logged("alert rules") { try await checkRules() } }
            polls += 1
            try? await clock.sleep(for: Self.eventPoll)
        }
        // Its own task, because this one is cancelled. For the end of a drain.
        await Task {
            await logged("last alert events") { try await withTimeout(Self.finalLimit) { try await self.pollEvents() } }
        }.value
    }

    /// The problems that the app shows now.
    func problems() async throws -> [Problem] { try await findings().found.compactMap(\.problem) }

    /// Sends the messages for the events that are new. A failed send is not
    /// tried again.
    func pollEvents() async throws {
        // The very first start begins at the newest event, so old history
        // sends nothing.
        guard var last = try store.lastAlertedEvent() else { return try store.saveLastAlertedEvent(store.newestEventID()) }
        let settings = try settingsIfHeard()
        while true {
            let events = try store.events(after: last, limit: Self.eventBatch)
            guard !events.isEmpty else { return }
            for event in events {
                do {
                    try await tell(event, settings)
                } catch {
                    // Cut off by the stop: the last poll sends it.
                    if Task.isCancelled { return try store.saveLastAlertedEvent(last) }
                    Log.warning("alert for event \(event.id): \(error.reason)")
                }
                last = event.id
            }
            try store.saveLastAlertedEvent(last)
        }
    }

    /// Sends a message for each problem that holds, once and then again only
    /// after a day or a week, and forgets the problems that ended.
    func checkRules() async throws {
        let settings = try settingsIfHeard()
        var (findings, unsure) = try await findings()
        findings += try pressureFindings()
        for finding in findings where finding.category.isWanted(settings) {
            await logged("alert \(finding.key)") { try await send(finding.message, onceFor: finding.key, resendAfter: finding.resendAfter) }
        }
        let holding = Set(findings.map(\.key))
        for var state in try store.alertStates() where state.active && state.key.hasPrefix(Self.rulePrefix) {
            let key = state.key.dropFirst(Self.rulePrefix.count)
            // Nobody knows whether it ended, so it is not told again as a new one.
            guard !holding.contains(state.key), !unsure.contains(where: { $0 == key || $0.last == ":" && key.hasPrefix($0) }) else { continue }
            state.active = false
            try store.save(state)
        }
    }

    /// Nil without a phone.
    private func settingsIfHeard() throws -> AlertSettings? { try phones.isEmpty() ? nil : store.alertSettings() }

    private func logged(_ what: String, _ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            if !Task.isCancelled { Log.warning("\(what): \(error.reason)") }
        }
    }

    private func tell(_ event: EventsPage.Event, _ settings: AlertSettings?) async throws {
        guard clock.now.since(event.at) <= Self.staleEvent else { return }
        switch event.kind {
        case .lifecycle where Category.lifecycle.isWanted(settings):
            try await phones.tell(
                PushMessage(title: event.sentence, body: "\(event.at.day(in: timeZone)), \(event.at.time(in: timeZone))", priority: .low))
        case .imageUpdated where Category.image.isWanted(settings):
            try await phones.tell(PushMessage(title: "Runner image updated", body: "\(event.sentence).", priority: .normal))
        case .vmFailed where Category.vm.isWanted(settings):
            try await send(
                PushMessage(
                    title: "A VM failed", body: "\(event.sentence). You hear of this at most once a day.", priority: .high),
                onceFor: "event:vm-failed")
        default: break
        }
    }

    /// Sends the message unless its key was sent a short while ago and has not
    /// cleared.
    private func send(_ message: PushMessage, onceFor key: String, resendAfter: Duration = resendAfter) async throws {
        var state = try store.alertState(key)
        if state.active, let sent = state.lastSentAt, clock.now.since(sent) < resendAfter { return }
        try await phones.tell(message)
        (state.active, state.lastSentAt) = (true, clock.now)
        try store.save(state)
    }

    // MARK: The rules

    /// `unsure` has the keys that cannot be checked now. One with a colon at its
    /// end stands for all that begin like it.
    private func findings() async throws -> (found: [Finding], unsure: [String]) {
        let repos = try store.repos().filter(\.takesJobs)
        var (findings, unsure) = try await tokenFindings(of: repos)
        let audiences = await checks.audiences
        findings += publicFindings(of: repos.filter { audiences[$0.fullName] == .anyone })
        unsure += repos.filter { audiences[$0.fullName] == nil }.map { "repo-public:\($0.id)" }
        do {
            findings += try await imageFindings()
            Log.worked("image states")
        } catch {
            Log.failed("image states", error)
            unsure += ["build-failed:", "image-missing:", "image-old:"]
        }
        return (findings + (try stuckFindings()), unsure)
    }

    /// At most one for a token, the reason that says most. A token that no
    /// repository takes jobs with is no problem.
    private func tokenFindings(of repos: [RepoRow]) async throws -> (found: [Finding], unsure: [String]) {
        let used = Set(repos.compactMap(\.tokenID))
        var findings: [Finding] = []
        var locked: [TokenRow] = []
        for token in try store.tokens() where used.contains(token.id) {
            switch await secrets.trouble(of: token.id) {
            case .missing:
                let text = "The token “\(token.name)” is not in the keychain any more. Paste it again."
                findings.append(
                    Finding("token-missing:\(token.id)", .setup, "Token missing", Problem(.tokenMissing, .error, text, about: token.id)))
            case .locked, .failed: locked.append(token)
            case .busy, nil:
                if let finding = await finding(about: token) { findings.append(finding) }
            }
        }
        if let first = locked.first {
            let isOne = locked.count == 1
            let text = isOne
                ? "macOS keeps the token “\(first.name)” from the runner, most likely after an update. Jobs wait until you allow it."
                : "macOS keeps \(locked.count) tokens from the runner, most likely after an update. Jobs wait until you allow it."
            let problem = Problem(.tokenLocked, .error, text, about: isOne ? first.id : nil)
            findings.insert(Finding("token-locked", .setup, "macOS keeps a token back", problem), at: 0)
        }
        let kinds = ["token-expiring", "token-expired", "token-rejected", "token-old"]
        return (findings, locked.flatMap { token in kinds.map { "\($0):\(token.id)" } })
    }

    /// For a token that can be read.
    private func finding(about token: TokenRow) async -> Finding? {
        let expiry = expiryFinding(token)
        if expiry?.problem?.level == .error { return expiry }
        return await refusalFinding(token) ?? expiry ?? ageFinding(token)
    }

    private func expiryFinding(_ token: TokenRow) -> Finding? {
        guard let expiry = token.expiresAt, expiry.since(clock.now) <= Self.tokenWarnAhead else { return nil }
        let name = "The token “\(token.name)”"
        let day = expiry.day(in: timeZone)
        guard clock.now < expiry else {
            let text = "\(name) expired on \(day). Jobs wait until you replace it."
            return Finding("token-expired:\(token.id)", .setup, "Token expired", Problem(.tokenExpiring, .error, text, about: token.id))
        }
        let when = switch daysUntil(expiry) {
        case 0: "today"
        case 1: "tomorrow, on \(day)"
        case let days: "in \(days) days, on \(day)"
        }
        let problem = Problem(.tokenExpiring, .warning, "\(name) expires \(when).", about: token.id)
        return Finding("token-expiring:\(token.id)", .setup, "Token expires soon", problem)
    }

    private func refusalFinding(_ token: TokenRow) async -> Finding? {
        guard token.status == .rejected else { return nil }
        let text = await checks.lack(of: token.id)?.sentence(about: "The token “\(token.name)”")
            ?? "GitHub refused the token “\(token.name)”. Jobs wait until you replace it."
        return Finding("token-rejected:\(token.id)", .setup, "Token refused", Problem(.tokenRejected, .error, text, about: token.id))
    }

    private func ageFinding(_ token: TokenRow) -> Finding? {
        let age = clock.now.since(token.savedAt)
        guard token.status == .ok, token.expiresAt == nil, age > Self.tokenOldAfter else { return nil }
        let text = "The token “\(token.name)” never expires and is \(Int(age / .days(1))) days old. Replace it now and then."
        return Finding(
            "token-old:\(token.id)", .setup, "Token is old", Problem(.tokenOld, .warning, text, about: token.id), .normal,
            resendAfter: Self.calmResendAfter)
    }

    private func publicFindings(of repos: [RepoRow]) -> [Finding] {
        repos.filter { !$0.acceptsPublic }.map { repo in
            let text = "\(repo.fullName) is public. This Mac runs no pull requests from forks until GitHub asks you about each one."
            return Finding(
                "repo-public:\(repo.id)", .setup, "Repository is public", Problem(.repoPublic, .warning, text, about: repo.id), .normal,
                resendAfter: Self.calmResendAfter)
        }
    }

    private func imageFindings() async throws -> [Finding] {
        let states = try await images.states()
        let names = Dictionary(uniqueKeysWithValues: try store.images().map { ($0.id, $0.name) })
        let repos = try store.repos()
        var findings: [Finding] = []
        for image in states {
            guard let name = names[image.id] else { continue }
            if image.lastFailed {
                let text = "The last build of the image “\(name)” failed. Open its log under Runner Images."
                findings.append(Finding("build-failed:\(image.id)", .setup, "Image build failed", Problem(.buildFailed, .error, text, about: image.id)))
            }
            if !image.built, repos.contains(where: { $0.enabled && $0.imageID == image.id }) {
                // The app shows the next step of the setup, or the job that waits.
                let text = "The image “\(name)” is missing. Build it under Runner Images."
                let problem = Problem(.imageMissing, .error, text, about: image.id)
                findings.append(Finding("image-missing:\(image.id)", .setup, "Runner image missing", problem).unshown())
            } else if let builtAt = image.builtAt, clock.now.since(builtAt) > Self.imageOldAfter {
                let days = Int(clock.now.since(builtAt).seconds / Duration.days(1).seconds)
                let text = "The image “\(name)” is \(days) days old. GitHub refuses runners that are too old. Rebuild it."
                let problem = Problem(.imageOld, .warning, text, about: image.id)
                findings.append(Finding("image-old:\(image.id)", .setup, "Runner image is old", problem, .normal))
            }
        }
        return findings
    }

    private func stuckFindings() throws -> [Finding] {
        let samples = Dictionary(grouping: try store.vmSamples(since: clock.now - Self.stuckWindow), by: \.vm)
        return samples.sorted { $0.key < $1.key }.compactMap { vm, readings in
            guard readings.count >= Self.stuckReadings, let first = readings.first, let last = readings.last,
                last.at.since(first.at) >= Self.stuckSpan,
                readings.allSatisfy({ reading in
                    reading.memLimitBytes > 0 && Double(reading.memUsedBytes) >= Self.stuckRatio * Double(reading.memLimitBytes)
                        && (reading.cpuPercent ?? 0) >= Self.stuckCPU
                })
            else { return nil }
            let job = JobVM(VM(name: vm, startedAt: first.at)).flatMap { try? store.job(in: $0)?.id }
            let percent = Int(100 * Double(last.memUsedBytes) / Double(last.memLimitBytes))
            let limit = (Double(last.memLimitBytes) / Double(1 << 30)).formatted(.number.precision(.fractionLength(0...1)).locale(.ofTexts))
            let text = "A job has used \(percent)% of its \(limit) GB of RAM since \(first.at.time(in: timeZone)). "
                + "It may be frozen. Look at it, and stop it when nothing moves."
            return Finding("stuck:\(vm)", .vm, "A job may be frozen", Problem(.workerStuck, .error, text, about: job))
        }
    }

    /// Only sends a message: the app shows the pressure of the Mac anyway.
    private func pressureFindings() throws -> [Finding] {
        let readings = try store.hostSamples(since: clock.now - Self.pressureWindow)
        guard readings.count >= Self.pressureReadings, let first = readings.first, let last = readings.last,
            last.at.since(first.at) >= Self.pressureSpan, readings.allSatisfy({ $0.pressure != .normal })
        else { return [] }
        let text = "This Mac has been short of RAM for \(Int(Self.pressureWindow.seconds / 60)) minutes. "
            + "Allow fewer jobs at the same time, or less RAM for each."
        // The kind is never seen, because the problem is not shown.
        return [Finding("host-pressure", .pressure, "Mac is short of RAM", Problem(.other, .warning, text)).unshown()]
    }

    /// By the calendar, so the next morning is one day away.
    private func daysUntil(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: clock.now), to: calendar.startOfDay(for: date)).day!
    }
}

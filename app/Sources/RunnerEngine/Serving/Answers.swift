import Foundation
import RunnerWire

/// Answers the requests of the apps.
struct Answers: Sendable {
    /// What the user reads instead of an answer.
    struct Refusal: Error, Equatable {
        var sentence: String
        var remedy: Remedy?
        init(_ sentence: String, _ remedy: Remedy? = nil) { (self.sentence, self.remedy) = (sentence, remedy) }

        static let unexpected = Refusal("The runner could not do this. Its log says why.", .log)

        /// For a question to GitHub that failed. `consequence` ends the
        /// sentence, like "the steps cannot be shown now".
        init(_ error: any Error, so consequence: String) {
            switch error {
            case GitHubError.offline: self.init("This Mac has no connection to the internet, so \(consequence).")
            case GitHubError.rateLimited: self.init("GitHub asks this Mac to wait, so \(consequence).")
            case GitHubError.tokenRefused, GitHubError.lacks: self.init("GitHub refused the token, so \(consequence).", .tokens)
            default: self.init("GitHub did not answer, so \(consequence).")
            }
        }
    }

    let store: Store
    let secrets: Secrets
    let checks: TokenChecks
    let scheduler: Scheduler
    let images: ImageBuilder
    let phones: PhoneBook
    let changes: Changes
    let guests: Guests
    let clock: any EngineClock
    let machine: MachineInfo
    /// For the dates that stand in sentences.
    var timeZone = TimeZone.autoupdatingCurrent

    /// The type of the answer is the one of the request in `EngineCall`.
    /// Throws a `Refusal`, or `CancellationError` when the task is cancelled.
    func answer(_ request: EngineRequest) async throws -> any Codable & Sendable {
        do {
            return try await reply(to: request)
        } catch let refusal as Refusal {
            throw refusal
        } catch let invalid as Invalid {
            throw Refusal(invalid.sentence)
        } catch let cancelled as CancellationError {
            throw cancelled
        } catch let error as ContainerError where error != .notFound {
            Log.error("container tool: \(error.reason)")
            throw Refusal("Apple’s container service does not answer.", .containers)
        } catch {
            // Only the name of the request: some of them carry a secret.
            let name = Mirror(reflecting: request).children.first?.label ?? "\(request)"
            Log.error("request \(name): \(error.reason)")
            throw Refusal.unexpected
        }
    }

    private func reply(to request: EngineRequest) async throws -> any Codable & Sendable {
        switch request {
        case .jobs(let query): try jobs(query)
        case .job(let id): try detail(ofJob: id)
        case .steps(let id): try await steps(ofJob: id)
        case .cancel(let id): try await cancel(job: id)
        case .series(let range): try series(range)
        case .events(let query): try events(query)

        case .runSettings: try store.runSettings()
        case .saveRunSettings(let settings): try await save(settings)
        case .alertSettings: try store.alertSettings()
        case .saveAlertSettings(let settings): try save(settings)

        case .pause(let end, let everything): try await pause(until: end, everything: everything)
        case .resume: try await resume()
        case .pauseRule: try store.pausePlan().rule
        case .savePauseRule(let rule): try await save(rule)

        case .phones: try phones.list()
        case .addPhone(let pass): try await addPhone(pass)
        case .testPhone(let id): try await testPhone(id)
        case .removePhone(let id): try removePhone(id)

        case .images: try await imageList()
        case .addImage(let recipe): try await addImage(recipe)
        case .updateImage(let id, let recipe): try await updateImage(id, recipe)
        case .deleteImage(let id): try await deleteImage(id)
        case .build(let id): try await build(image: id)
        case .stopBuild: await stopBuild()
        case .buildLog(let id): try await buildLog(id)

        case .repos: try await repos()
        case .addRepo(let settings): try await addRepo(settings)
        case .updateRepo(let id, let settings): try await updateRepo(id, settings)
        case .deleteRepo(let id): try await deleteRepo(id)
        case .requireApproval(let id): try await requireApproval(in: id)
        case .acceptPublic(let id): try await acceptPublic(id)

        case .tokens: try tokens()
        case .addToken(let draft): try await addToken(draft)
        case .replaceToken(let id, let secret): try await replaceToken(id, secret: secret)
        case .deleteToken(let id): try await deleteToken(id)
        case .checkToken(let id): try await checkToken(id)
        case .reachableRepos(let id): try await reachableRepos(ofToken: id)
        case .unlockTokens: try await unlockTokens()

        case .guests: try await guests.list(at: clock.now)
        case .invite: try await invite()
        case .removeGuest(let id): try await removeGuest(id)
        }
    }

    /// Records a change of the setup. A failed write only costs the line in
    /// the list.
    func note(_ text: String) {
        do {
            try store.addEvent(.setup, text, at: clock.now)
        } catch {
            Log.warning("save an event: \(error.reason)")
        }
    }

    /// "owner/name" of every repository that `uses` picks.
    func names(ofReposWhere uses: (RepoRow) -> Bool) throws -> [String] {
        try store.repos().filter(uses).map(\.fullName)
    }
}

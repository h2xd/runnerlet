import Foundation

/// Everything that an app can ask an engine.
public enum EngineRequest: Codable, Sendable, Equatable {
    case jobs(JobQuery)
    case job(Job.ID)
    case steps(job: Job.ID)
    case cancel(job: Job.ID)
    case series(SeriesRange)
    case events(EventQuery)

    case runSettings
    case saveRunSettings(RunSettings)
    case alertSettings
    case saveAlertSettings(AlertSettings)

    /// New jobs wait until then, or until `resume`. With `everything`, also
    /// those that the pattern of the rule does not pick.
    case pause(until: Date?, everything: Bool)
    /// Ends the pause that holds now, also one that came by the hour.
    case resume
    case pauseRule
    case savePauseRule(PauseRule)

    /// The phones that hear from the engine.
    case phones
    case addPhone(PhonePass)
    case testPhone(Phone.ID)
    case removePhone(Phone.ID)

    case images
    case addImage(ImageRecipe)
    case updateImage(RunnerImage.ID, ImageRecipe)
    case deleteImage(RunnerImage.ID)
    case build(image: RunnerImage.ID)
    /// Ends the build that runs.
    case stopBuild
    case buildLog(ImageList.Build.ID)

    case repos
    case addRepo(RepoSettings)
    case updateRepo(Repo.ID, RepoSettings)
    case deleteRepo(Repo.ID)
    /// Tells GitHub to ask a maintainer before a pull request from outside
    /// runs a workflow of this public repository.
    case requireApproval(Repo.ID)
    /// The user knows that this repository is public.
    case acceptPublic(Repo.ID)

    case tokens
    case addToken(TokenDraft)
    case replaceToken(Token.ID, secret: String)
    case deleteToken(Token.ID)
    case checkToken(Token.ID)
    /// The repositories that a token reaches.
    case reachableRepos(Token.ID)
    /// Lets macOS ask the user whether the engine may read its tokens.
    case unlockTokens

    /// The other Macs that may watch this one.
    case guests
    case invite
    case removeGuest(UUID)

    /// Whether the answer may wait for the user or for a VM. All others come
    /// within seconds.
    public var isSlow: Bool {
        switch self {
        case .unlockTokens, .cancel, .stopBuild: true
        default: false
        }
    }

    /// Whether another Mac may ask this. It only watches, or cancels a job.
    public var isForWatchers: Bool {
        switch self {
        case .jobs, .job, .steps, .cancel, .series, .events: true
        case .runSettings, .saveRunSettings, .alertSettings, .saveAlertSettings,
            .pause, .resume, .pauseRule, .savePauseRule,
            .phones, .addPhone, .testPhone, .removePhone,
            .images, .addImage, .updateImage, .deleteImage, .build, .stopBuild, .buildLog,
            .repos, .addRepo, .updateRepo, .deleteRepo, .requireApproval, .acceptPublic,
            .tokens, .addToken, .replaceToken, .deleteToken, .checkToken, .reachableRepos, .unlockTokens,
            .guests, .invite, .removeGuest: false
        }
    }
}

/// Which jobs to list. The running ones come first, then the last finish.
public struct JobQuery: Codable, Sendable, Equatable {
    /// Nil means of every repository.
    public var repoId: Repo.ID?
    /// Nil means whatever their result.
    public var result: JobResult?
    /// Only the jobs behind this one.
    public var after: Job.ID?
    /// Only the jobs that passed or failed and whose usage is known. These
    /// are the ones that a hint for the limits looks at.
    public var measured: Bool?

    public init(repoId: Repo.ID? = nil, result: JobResult? = nil, after: Job.ID? = nil, measured: Bool? = nil) {
        (self.repoId, self.result, self.after, self.measured) = (repoId, result, after, measured)
    }
}

/// Which events to list, the newest first.
public struct EventQuery: Codable, Sendable, Equatable {
    /// Nil means all of them.
    public var group: EventGroup?
    /// Only the events behind this one.
    public var after: EventsPage.Event.ID?

    public init(group: EventGroup? = nil, after: EventsPage.Event.ID? = nil) { (self.group, self.after) = (group, after) }
}

/// A request together with the type of its answer.
public struct EngineCall<Answer: Codable & Sendable>: Sendable, Equatable {
    public let request: EngineRequest
    fileprivate init(_ request: EngineRequest) { self.request = request }
}

extension EngineCall<JobsPage> { public static func jobs(_ query: JobQuery) -> Self { Self(.jobs(query)) } }
extension EngineCall<JobDetail> { public static func job(_ id: Job.ID) -> Self { Self(.job(id)) } }
extension EngineCall<JobSteps> { public static func steps(job id: Job.ID) -> Self { Self(.steps(job: id)) } }
extension EngineCall<Series> { public static func series(_ range: SeriesRange) -> Self { Self(.series(range)) } }
extension EngineCall<EventsPage> { public static func events(_ query: EventQuery) -> Self { Self(.events(query)) } }
extension EngineCall<RunSettings> { public static var runSettings: Self { Self(.runSettings) } }
extension EngineCall<AlertSettings> { public static var alertSettings: Self { Self(.alertSettings) } }
extension EngineCall<PauseRule> { public static var pauseRule: Self { Self(.pauseRule) } }
extension EngineCall<PhoneList> { public static var phones: Self { Self(.phones) } }
extension EngineCall<ImageList> { public static var images: Self { Self(.images) } }
extension EngineCall<BuildLog> { public static func buildLog(_ id: ImageList.Build.ID) -> Self { Self(.buildLog(id)) } }
extension EngineCall<RepoList> { public static var repos: Self { Self(.repos) } }
extension EngineCall<TokenList> { public static var tokens: Self { Self(.tokens) } }
extension EngineCall<GuestList> { public static var guests: Self { Self(.guests) } }
extension EngineCall<Invitation> { public static var invite: Self { Self(.invite) } }
extension EngineCall<ReachableRepos> { public static func reachableRepos(of token: Token.ID) -> Self { Self(.reachableRepos(token)) } }

extension EngineCall<Entry> {
    public static func addImage(_ recipe: ImageRecipe) -> Self { Self(.addImage(recipe)) }
    public static func updateImage(_ id: RunnerImage.ID, _ recipe: ImageRecipe) -> Self { Self(.updateImage(id, recipe)) }
    public static func build(image id: RunnerImage.ID) -> Self { Self(.build(image: id)) }
}

extension EngineCall<TokenCheck> {
    public static func addToken(_ draft: TokenDraft) -> Self { Self(.addToken(draft)) }
    public static func replaceToken(_ id: Token.ID, secret: String) -> Self { Self(.replaceToken(id, secret: secret)) }
    public static func checkToken(_ id: Token.ID) -> Self { Self(.checkToken(id)) }
}

extension EngineCall<Done> {
    public static func cancel(job id: Job.ID) -> Self { Self(.cancel(job: id)) }
    public static func save(_ run: RunSettings) -> Self { Self(.saveRunSettings(run)) }
    public static func save(_ alerts: AlertSettings) -> Self { Self(.saveAlertSettings(alerts)) }
    public static func pause(until end: Date?, everything: Bool) -> Self { Self(.pause(until: end, everything: everything)) }
    public static var resume: Self { Self(.resume) }
    public static func save(_ rule: PauseRule) -> Self { Self(.savePauseRule(rule)) }
    public static func addPhone(_ pass: PhonePass) -> Self { Self(.addPhone(pass)) }
    public static func testPhone(_ id: Phone.ID) -> Self { Self(.testPhone(id)) }
    public static func removePhone(_ id: Phone.ID) -> Self { Self(.removePhone(id)) }
    public static func deleteImage(_ id: RunnerImage.ID) -> Self { Self(.deleteImage(id)) }
    public static var stopBuild: Self { Self(.stopBuild) }
    public static func addRepo(_ settings: RepoSettings) -> Self { Self(.addRepo(settings)) }
    public static func updateRepo(_ id: Repo.ID, _ settings: RepoSettings) -> Self { Self(.updateRepo(id, settings)) }
    public static func deleteRepo(_ id: Repo.ID) -> Self { Self(.deleteRepo(id)) }
    public static func requireApproval(in id: Repo.ID) -> Self { Self(.requireApproval(id)) }
    public static func acceptPublic(_ id: Repo.ID) -> Self { Self(.acceptPublic(id)) }
    public static func deleteToken(_ id: Token.ID) -> Self { Self(.deleteToken(id)) }
    public static var unlockTokens: Self { Self(.unlockTokens) }
    public static func removeGuest(_ id: UUID) -> Self { Self(.removeGuest(id)) }
}

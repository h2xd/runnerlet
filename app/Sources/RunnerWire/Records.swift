import Foundation

// The answers and the settings behind the pages of the window, as the engine
// puts them on the wire.

public struct JobsPage: Codable, Sendable {
    public var jobs: [Job]
    public var more: Bool
    public init(jobs: [Job], more: Bool) { (self.jobs, self.more) = (jobs, more) }
}

public struct JobDetail: Codable, Sendable {
    public struct Point: Codable, Sendable, Identifiable {
        public var at: Date
        public var memUsedBytes: Int64
        public var cpuPercent: Double?
        public var id: Date { at }
        public init(at: Date, memUsedBytes: Int64, cpuPercent: Double?) {
            (self.at, self.memUsedBytes, self.cpuPercent) = (at, memUsedBytes, cpuPercent)
        }
    }
    public var job: Job
    public var vm: String
    public var githubUrl: URL?
    public var memLimitBytes: Int64
    public var memPeakBytes: Int64
    public var memWarning: Bool
    public var points: [Point]

    public init(job: Job, vm: String, githubUrl: URL?, memLimitBytes: Int64, memPeakBytes: Int64, memWarning: Bool, points: [Point]) {
        (self.job, self.vm, self.githubUrl) = (job, vm, githubUrl)
        (self.memLimitBytes, self.memPeakBytes, self.memWarning, self.points) = (memLimitBytes, memPeakBytes, memWarning, points)
    }
}

public struct JobSteps: Codable, Sendable {
    public struct Step: Codable, Sendable, Equatable, Identifiable {
        public var number: Int
        public var name: String
        /// Nil while the step waits.
        public var result: JobResult?
        public var startedAt: Date?
        public var finishedAt: Date?

        public var id: Int { number }
        public var duration: TimeInterval? {
            guard let startedAt, let finishedAt else { return nil }
            return max(0, finishedAt.timeIntervalSince(startedAt))
        }

        public init(number: Int, name: String, result: JobResult?, startedAt: Date? = nil, finishedAt: Date? = nil) {
            (self.number, self.name, self.result, self.startedAt, self.finishedAt) = (number, name, result, startedAt, finishedAt)
        }
    }
    public var steps: [Step]
    public init(steps: [Step]) { self.steps = steps }
}

public enum SeriesRange: String, Codable, CaseIterable, Sendable, Identifiable {
    case hour = "1h", day = "24h", week = "7d", month = "30d"
    public var id: Self { self }
}

public struct Series: Codable, Sendable {
    public struct Point: Codable, Sendable, Identifiable {
        public var at: Date
        public var cpuPercent: Double?
        public var cpuPeakPercent: Double?
        public var jobsCpuPercent: Double?
        public var memUsedPercent: Double
        public var pressure: Pressure
        public var running: Int
        public var id: Date { at }

        public init(
            at: Date, cpuPercent: Double?, cpuPeakPercent: Double?, jobsCpuPercent: Double?, memUsedPercent: Double, pressure: Pressure, running: Int
        ) {
            (self.at, self.cpuPercent, self.cpuPeakPercent, self.jobsCpuPercent) = (at, cpuPercent, cpuPeakPercent, jobsCpuPercent)
            (self.memUsedPercent, self.pressure, self.running) = (memUsedPercent, pressure, running)
        }
    }
    public var from: Date
    public var to: Date
    /// Two points further apart than this have no line between them: the
    /// runner was off.
    public var gapSeconds: Double
    public var host: [Point]

    public init(from: Date, to: Date, gapSeconds: Double, host: [Point]) {
        (self.from, self.to, self.gapSeconds, self.host) = (from, to, gapSeconds, host)
    }
}

public struct EventsPage: Codable, Sendable {
    public struct Event: Codable, Sendable, Identifiable {
        public var id: Int64
        public var at: Date
        public var kind: EventKind
        public var text: String
        public init(id: Int64, at: Date, kind: EventKind, text: String) { (self.id, self.at, self.kind, self.text) = (id, at, kind, text) }
    }
    public var events: [Event]
    public var more: Bool
    public init(events: [Event], more: Bool) { (self.events, self.more) = (events, more) }
}

/// The engine keeps its lines short. People read them as sentences, in the app and on the phone.
extension EventsPage.Event {
    public var sentence: String {
        if kind == .lifecycle {
            switch text {
            case "stopped": return "The runner stopped"
            case "drain started": return "The runner stops when its jobs are done"
            case "drain finished": return "The last job is done, so the runner stops"
            default:
                if text.hasPrefix("started ") { return "The runner started, version \(text.dropFirst(8))" }
            }
        }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// Something that happened. Some of them also become a push message.
public enum EventKind: String, Codable, Sendable {
    /// A change of the settings.
    case setup
    case token
    /// The engine started or stopped.
    case lifecycle
    /// A job started or ended.
    case vm
    case vmFailed = "vm_failed"
    case imageUpdated = "image_updated"
    case buildFailed = "build_failed"
}

/// The kinds of events that belong together in the list.
public enum EventGroup: String, Codable, CaseIterable, Sendable {
    case jobs, images, setup, runner

    public var kinds: [EventKind] {
        switch self {
        case .jobs: [.vm, .vmFailed]
        case .images: [.imageUpdated, .buildFailed]
        case .setup: [.setup, .token]
        case .runner: [.lifecycle]
        }
    }
}

/// Which jobs this Mac takes, and the limits for their VMs. The places are one
/// pool for all repositories.
public struct RunSettings: Codable, Sendable, Equatable {
    public static let jobsAtOnce = 1...64
    /// Less has no room for Linux, the runner and a job.
    public static let leastMemoryMB = 512

    public var maxVms: Int
    /// Like "3g", "3584m" or a number of bytes.
    public var memory: String
    public var cpus: Int
    public var pollSeconds: Int
    /// A `JobPattern` for the jobs that this Mac takes. Empty for all of them.
    public var jobPattern: String
    /// Turns the pattern around: this Mac takes all jobs but those that match.
    public var leavesMatches: Bool

    public init(
        maxVms: Int = 2, memory: String = "3g", cpus: Int = 4, pollSeconds: Int = 15, jobPattern: String = "", leavesMatches: Bool = false
    ) {
        (self.maxVms, self.memory, self.cpus, self.pollSeconds) = (maxVms, memory, cpus, pollSeconds)
        (self.jobPattern, self.leavesMatches) = (jobPattern, leavesMatches)
    }
}

/// What the phones hear about.
public struct AlertSettings: Codable, Sendable, Equatable {
    /// A token that expires or is refused; a failed, missing or old image.
    public var setupProblems: Bool
    /// A stuck worker, or a VM that keeps failing.
    public var vmTrouble: Bool
    public var pressure: Bool
    public var lifecycle: Bool
    public var imageUpdated: Bool

    public init(
        setupProblems: Bool = true, vmTrouble: Bool = true, pressure: Bool = false, lifecycle: Bool = false, imageUpdated: Bool = true
    ) {
        (self.setupProblems, self.vmTrouble) = (setupProblems, vmTrouble)
        (self.pressure, self.lifecycle, self.imageUpdated) = (pressure, lifecycle, imageUpdated)
    }
}

/// What goes into an image. A workflow asks for it by `name`.
public struct ImageRecipe: Codable, Sendable, Equatable {
    public var name: String
    public var baseImage: String
    /// Empty means the newest.
    public var runnerVersion: String
    public var extraPackages: [String]

    public init(name: String = "", baseImage: String = "", runnerVersion: String = "", extraPackages: [String] = []) {
        (self.name, self.baseImage, self.runnerVersion, self.extraPackages) = (name, baseImage, runnerVersion, extraPackages)
    }
}

/// An image that jobs start from.
public struct RunnerImage: Codable, Sendable, Identifiable {
    public var id: Int64
    public var recipe: ImageRecipe
    /// "owner/name" of every repository that has it.
    public var usedBy: [String]
    /// Whether it is on the Mac. Jobs can start from it.
    public var built: Bool
    public var builtAt: Date?
    /// Whether the recipe is newer than what is built.
    public var changed: Bool
    public var building: Bool
    public var lastBuildId: Int64?
    public var lastFailed: Bool

    public init(
        id: Int64, recipe: ImageRecipe, usedBy: [String], built: Bool, builtAt: Date?, changed: Bool, building: Bool,
        lastBuildId: Int64?, lastFailed: Bool
    ) {
        (self.id, self.recipe, self.usedBy, self.built, self.builtAt) = (id, recipe, usedBy, built, builtAt)
        (self.changed, self.building, self.lastBuildId, self.lastFailed) = (changed, building, lastBuildId, lastFailed)
    }
}

public struct ImageList: Codable, Sendable {
    public struct Build: Codable, Sendable, Identifiable {
        public enum Status: String, Codable, Sendable { case running, ok, failed, stopped }
        public var id: Int64
        public var imageId: Int64
        public var startedAt: Date
        public var finishedAt: Date?
        public var status: Status
        public var runnerVersion: String
        public var baseImage: String

        public init(id: Int64, imageId: Int64, startedAt: Date, finishedAt: Date?, status: Status, runnerVersion: String, baseImage: String) {
            (self.id, self.imageId, self.startedAt, self.finishedAt) = (id, imageId, startedAt, finishedAt)
            (self.status, self.runnerVersion, self.baseImage) = (status, runnerVersion, baseImage)
        }
    }
    public var images: [RunnerImage]
    /// Of all images, the newest first.
    public var builds: [Build]
    /// Whether the container tool said which images are on the Mac. When it
    /// did not, `built` says nothing.
    public var isCertain: Bool
    public init(images: [RunnerImage], builds: [Build], isCertain: Bool = true) {
        (self.images, self.builds, self.isCertain) = (images, builds, isCertain)
    }
}

public struct BuildLog: Codable, Sendable {
    public var text: String
    public var done: Bool
    public var truncated: Bool
    public init(text: String, done: Bool, truncated: Bool) { (self.text, self.done, self.truncated) = (text, done, truncated) }
}

public struct RepoSettings: Codable, Sendable, Equatable {
    public var owner: String
    public var name: String
    public var label: String
    /// 0 means none yet. Such a repository gets no jobs.
    public var tokenId: Int64
    /// What its jobs start from.
    public var imageId: Int64
    public var drainMinutes: Int
    public var enabled: Bool

    public init(
        owner: String = "", name: String = "", label: String = "", tokenId: Int64 = 0, imageId: Int64 = 0,
        drainMinutes: Int = 60, enabled: Bool = true
    ) {
        (self.owner, self.name, self.label, self.tokenId, self.imageId) = (owner, name, label, tokenId, imageId)
        (self.drainMinutes, self.enabled) = (drainMinutes, enabled)
    }
}

public struct Repo: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64
    public var settings: RepoSettings
    /// Nil until GitHub says it.
    public var audience: Audience?

    public init(id: Int64, settings: RepoSettings, audience: Audience? = nil) {
        (self.id, self.settings, self.audience) = (id, settings, audience)
    }
}

/// Whose pull requests can start a workflow of a repository.
public enum Audience: String, Codable, Sendable {
    /// It is private.
    case members
    /// It is public, and GitHub asks a maintainer about everyone else.
    case approved
    /// It is public, and GitHub does not ask about some people.
    case anyone
}

public struct RepoList: Codable, Sendable {
    public var repos: [Repo]
    public init(repos: [Repo]) { self.repos = repos }
}

/// A GitHub token as the engine tells about it. The secret never comes back.
public struct Token: Codable, Sendable, Identifiable, Equatable {
    /// What GitHub said the last time.
    public enum Status: String, Codable, Sendable {
        case unchecked = "", ok, rejected
        /// GitHub could not be asked.
        case error
    }
    public var id: Int64
    public var name: String
    public var expiresAt: Date?
    public var lastCheckedAt: Date?
    public var lastStatus: Status
    public var usedBy: [String]

    public init(id: Int64, name: String, expiresAt: Date? = nil, lastCheckedAt: Date? = nil, lastStatus: Status, usedBy: [String]) {
        (self.id, self.name, self.expiresAt, self.lastCheckedAt) = (id, name, expiresAt, lastCheckedAt)
        (self.lastStatus, self.usedBy) = (lastStatus, usedBy)
    }
}

public struct TokenList: Codable, Sendable {
    public var tokens: [Token]
    public init(tokens: [Token]) { self.tokens = tokens }
}

public struct TokenDraft: Codable, Sendable, Equatable {
    public var name: String
    public var secret: String
    public init(name: String = "", secret: String = "") { (self.name, self.secret) = (name, secret) }
}

public struct TokenCheck: Codable, Sendable {
    public var id: Int64
    public var accepted: Bool
    public var message: String
    public init(id: Int64, accepted: Bool, message: String) { (self.id, self.accepted, self.message) = (id, accepted, message) }
}

/// What a token can see on GitHub, the last changed first.
public struct ReachableRepos: Codable, Sendable, Equatable {
    public struct Repo: Codable, Sendable, Equatable, Identifiable {
        /// "owner/name".
        public var name: String
        public var isPrivate: Bool
        public var id: String { name }
        public init(name: String, isPrivate: Bool) { (self.name, self.isPrivate) = (name, isPrivate) }
    }
    public var repos: [Repo]
    public init(repos: [Repo]) { self.repos = repos }
}

/// The engine did what it was asked. The message says so to the user.
public struct Done: Codable, Equatable, Sendable {
    public var message: String
    /// Only when a part of it did not work.
    public var remedy: Remedy?
    public init(message: String, remedy: Remedy? = nil) { (self.message, self.remedy) = (message, remedy) }
}

/// What the engine added or changed.
public struct Entry: Codable, Sendable {
    public var id: Int64
    public init(id: Int64) { self.id = id }
}

import RunnerWire

/// Tells the connected apps what changed.
///
/// While anyone listens, it reads a few cheap values every 2 seconds and
/// publishes the topics whose values changed. A listener keeps one set of
/// pending topics, so a slow one never holds up the others.
actor Changes {
    static let every: Duration = .seconds(2)
    /// The problem check may read tokens and builds, so it runs only every
    /// so many looks.
    static let looksPerProblemCheck = 10
    static let maxListeners = 32

    struct TooManyListeners: Error {}

    struct Listener: Sendable {
        var id: Int
        /// Gets a value when topics are pending.
        var signals: AsyncStream<Void>
    }

    private struct Subscriber {
        var pending: Set<Topic> = []
        var isWatcher: Bool
        var signal: AsyncStream<Void>.Continuation
    }

    /// What was there at the last look. A value that was never read is nil.
    private struct Seen: Sendable {
        var marks: StoreMarks?
        var state: SchedulerState?
        var images: [ImageState]?
        var problems: [Problem]?
    }

    private let store: Store
    private let scheduler: Scheduler
    private let images: ImageBuilder
    private let alerts: AlertCenter
    private let clock: any EngineClock

    private var subscribers: [Int: Subscriber] = [:]
    private var lastID = 0
    private var revision = 0
    private var firstLook: Task<Seen, Never>?
    private var watcher: Task<Void, Never>?

    init(store: Store, scheduler: Scheduler, images: ImageBuilder, alerts: AlertCenter, clock: any EngineClock) {
        (self.store, self.scheduler, self.images, self.alerts, self.clock) = (store, scheduler, images, alerts, clock)
    }

    /// Whatever changes after this returns gets published to the listener.
    /// Call `leave` in the end.
    func listen(asWatcher isWatcher: Bool = false) async throws(TooManyListeners) -> Listener {
        guard subscribers.count < Self.maxListeners else { throw TooManyListeners() }
        lastID += 1
        let id = lastID
        let (signals, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = Subscriber(isWatcher: isWatcher, signal: signal)
        if watcher == nil { startWatching() }
        _ = await firstLook?.value
        return Listener(id: id, signals: signals)
    }

    func leave(_ id: Int) {
        subscribers.removeValue(forKey: id)?.signal.finish()
        guard subscribers.isEmpty else { return }
        watcher?.cancel()
        (watcher, firstLook) = (nil, nil)
    }

    /// Ends the sessions of all other Macs. Those that may still watch come
    /// back at once.
    func hangUpWatchers() {
        for subscriber in subscribers.values where subscriber.isWatcher { subscriber.signal.finish() }
    }

    func publish(_ topics: Set<Topic>) {
        guard !topics.isEmpty else { return }
        revision += 1
        for id in subscribers.keys {
            subscribers[id]?.pending.formUnion(topics)
            subscribers[id]?.signal.yield()
        }
    }

    /// The pending topics of a listener, which has none after this. The
    /// revision counts the publications, so that two listeners with the same
    /// one can share what they send.
    func take(_ id: Int) -> (topics: Set<Topic>, revision: Int) {
        let topics = subscribers[id]?.pending ?? []
        subscribers[id]?.pending = []
        return (topics, revision)
    }

    private func startWatching() {
        let first = Task { await look(after: Seen(), checkProblems: true) }
        firstLook = first
        watcher = Task { [clock] in
            var seen = await first.value
            var looks = 1
            while true {
                do { try await clock.sleep(for: Self.every) } catch { return }
                let now = await look(after: seen, checkProblems: looks % Self.looksPerProblemCheck == 0)
                guard !Task.isCancelled else { return }
                publish(Self.topics(between: seen, and: now))
                seen = now
                looks += 1
            }
        }
    }

    /// A value that cannot be read stays as it was.
    private func look(after last: Seen, checkProblems: Bool) async -> Seen {
        var seen = last
        seen.marks = read("look for changes") { try store.marks() } ?? last.marks
        seen.state = await scheduler.state
        do {
            seen.images = try await images.states()
            Log.worked("image states")
        } catch {
            Log.failed("image states", error)
        }
        if checkProblems {
            do {
                seen.problems = try await alerts.problems()
                Log.worked("look for problems")
            } catch {
                Log.failed("look for problems", error)
            }
        }
        return seen
    }

    private func read<T>(_ source: String, _ work: () throws -> T) -> T? {
        do {
            let value = try work()
            Log.worked(source)
            return value
        } catch {
            Log.failed(source, error)
            return nil
        }
    }

    private static func topics(between old: Seen, and new: Seen) -> Set<Topic> {
        var topics: Set<Topic> = []
        func compare<T: Equatable>(_ a: T?, _ b: T?, _ topic: Topic) {
            if let a, let b, a != b { topics.insert(topic) }
        }
        compare(old.marks.map { [$0.newestJob, $0.openJobs, $0.newestFinish, $0.finishedJobs] },
            new.marks.map { [$0.newestJob, $0.openJobs, $0.newestFinish, $0.finishedJobs] }, .jobs)
        compare(old.marks.map { [$0.newestVMSample, $0.newestHostSample] }, new.marks.map { [$0.newestVMSample, $0.newestHostSample] }, .samples)
        compare(old.marks?.newestEvent, new.marks?.newestEvent, .events)
        compare(old.state, new.state, .state)
        compare(old.images, new.images, .build)
        compare(old.problems, new.problems, .problems)
        return topics
    }
}

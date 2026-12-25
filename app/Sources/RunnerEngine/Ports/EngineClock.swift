import Foundation

/// The time, so that tests can set it.
protocol EngineClock: Sendable {
    var now: Date { get }
    /// Throws `CancellationError` when the task is cancelled.
    func sleep(for duration: Duration) async throws
}

struct SystemClock: EngineClock {
    var now: Date { .now }

    /// Wakes up to a tenth later, so that macOS can put wakeups together.
    func sleep(for duration: Duration) async throws {
        try await Task.sleep(for: duration, tolerance: duration / 10)
    }
}

extension Date {
    static func + (date: Date, duration: Duration) -> Date { date.addingTimeInterval(duration.seconds) }
    static func - (date: Date, duration: Duration) -> Date { date.addingTimeInterval(-duration.seconds) }
    func since(_ earlier: Date) -> Duration { .seconds(timeIntervalSince(earlier)) }
}

extension Duration {
    static func minutes(_ count: Int) -> Duration { .seconds(count * 60) }
    static func hours(_ count: Int) -> Duration { .seconds(count * 3600) }
    static func days(_ count: Int) -> Duration { .seconds(count * 86400) }

    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}

struct TimedOut: Error {}

/// Runs `work` and throws `TimedOut` when it takes longer than `limit`. The
/// work is cancelled then, and this waits until it is back. The limit is real
/// time, also in tests.
func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask(operation: work)
        group.addTask {
            try await Task.sleep(for: limit)
            throw TimedOut()
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

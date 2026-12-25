import Foundation
import Synchronization
@testable import RunnerEngine

/// A clock that only moves when it is told to.
final class FakeClock: EngineClock {
    private struct Sleeper {
        var id: Int
        var until: Date
        var wake: CheckedContinuation<Void, any Error>
    }

    private struct Time {
        var now: Date
        var sleepers: [Sleeper] = []
        var cancelled: Set<Int> = []
        var lastID = 0
    }

    private let time: Mutex<Time>

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { time = Mutex(Time(now: start)) }

    var now: Date { time.withLock(\.now) }
    /// How many tasks wait for the time.
    var sleepers: Int { time.withLock(\.sleepers.count) }

    func sleep(for duration: Duration) async throws {
        let id = time.withLock { time in
            time.lastID += 1
            return time.lastID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                let cancelled = time.withLock { time in
                    if time.cancelled.remove(id) != nil { return true }
                    time.sleepers.append(Sleeper(id: id, until: time.now + duration, wake: wake))
                    return false
                }
                if cancelled { wake.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let sleeper = time.withLock { time -> Sleeper? in
                guard let at = time.sleepers.firstIndex(where: { $0.id == id }) else {
                    time.cancelled.insert(id)
                    return nil
                }
                return time.sleepers.remove(at: at)
            }
            sleeper?.wake.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = time.withLock { time in
            time.now = time.now + duration
            let now = time.now
            let due = time.sleepers.filter { $0.until <= now }
            time.sleepers.removeAll { $0.until <= now }
            return due
        }
        for sleeper in due.sorted(by: { $0.until < $1.until }) { sleeper.wake.resume() }
    }
}

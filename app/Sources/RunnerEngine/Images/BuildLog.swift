import Foundation
import Synchronization

/// Collects what a build writes, from any thread. It keeps the newest part, and
/// hands the text over to be saved at most once per interval while output
/// arrives.
final class BuildLogBuffer: Sendable {
    static let cutMarker = "[earlier output cut]\n"

    private struct State {
        var bytes: [UInt8] = []
        var cut = false
        var savedAt: Date
        var closed = false
    }

    private let cap: Int
    private let interval: Duration
    private let clock: any EngineClock
    private let save: @Sendable (String) -> Void
    private let state: Mutex<State>

    /// `cap` is in bytes.
    init(cap: Int, every interval: Duration, clock: any EngineClock, save: @escaping @Sendable (String) -> Void) {
        (self.cap, self.interval, self.clock, self.save) = (cap, interval, clock, save)
        state = Mutex(State(savedAt: clock.now))
    }

    func append(_ data: Data) {
        state.withLock { state in
            state.bytes.append(contentsOf: data)
            // Compacting only at twice the cap copies the tail rarely.
            if state.bytes.count > 2 * cap {
                state.bytes.removeFirst(state.bytes.count - cap)
                state.cut = true
            }
            let now = clock.now
            guard !state.closed, now.since(state.savedAt) >= interval else { return }
            state.savedAt = now
            save(text(of: state))
        }
    }

    func line(_ text: String) { append(Data("\(text)\n".utf8)) }

    var text: String { state.withLock { text(of: $0) } }

    /// Saves nothing from here on, so that late output cannot overwrite the
    /// final log. Returns that log.
    func close() -> String {
        state.withLock { state in
            state.closed = true
            return text(of: state)
        }
    }

    private func text(of state: State) -> String {
        guard state.cut || state.bytes.count > cap else { return String(decoding: state.bytes, as: UTF8.self) }
        var tail = state.bytes.suffix(cap - Self.cutMarker.utf8.count)
        // Starts with a whole line, unless that line is very long.
        if let end = tail.prefix(4096).firstIndex(of: UInt8(ascii: "\n")) { tail = tail[(end + 1)...] }
        return Self.cutMarker + String(decoding: tail, as: UTF8.self)
    }
}

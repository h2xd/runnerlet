import Foundation
import Synchronization

/// Lines for the log file of the engine, which is where launchd puts what it
/// writes to stderr. A token never goes in here.
enum Log {
    /// Nil when stderr is not a file of the engine.
    private static let file = Mutex<LogFile?>(nil)

    /// From now on, the file stays small.
    static func keepShort(_ path: URL) { file.withLock { $0 = LogFile(path: path) } }

    static func info(_ text: String) { write("info", text) }
    static func warning(_ text: String) { write("warning", text) }
    static func error(_ text: String) { write("error", text) }

    /// What the log said last about each source that does not work.
    private static let failures = Mutex<[String: String]>([:])

    /// For a source that is asked again and again: says once what is wrong, and
    /// again when that changes or when the source worked in between.
    static func failed(_ source: String, _ error: any Error) {
        let reason = error.reason
        let isNew = failures.withLock { $0.updateValue(reason, forKey: source) != reason }
        if isNew { warning("\(source): \(reason)") }
    }

    static func worked(_ source: String) { failures.withLock { $0[source] = nil } }

    private static func write(_ level: String, _ text: String) {
        let style = Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: .autoupdatingCurrent)
        let time = Date.now.formatted(style.year().month().day().time(includingFractionalSeconds: false))
        let line = "\(time) \(level): \(text.line(upTo: .max))\n"
        file.withLock { file in
            file?.shorten()
            // On a full disk, the other kind of write ends the program.
            try? FileHandle.standardError.write(contentsOf: Data(line.utf8))
        }
    }
}

/// A file that launchd holds open, so it can lose its beginning but not be
/// replaced.
struct LogFile {
    var path: URL
    var limit = 4 << 20
    /// What stays of a file that got too long.
    var rest = 1 << 20

    func shorten() {
        guard let file = try? FileHandle(forUpdating: path) else { return }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd(), end > limit, (try? file.seek(toOffset: end - UInt64(rest))) != nil,
              let tail = try? file.readToEnd() else { return }
        let lines = tail.firstIndex(of: UInt8(ascii: "\n")).map { tail[($0 + 1)...] } ?? tail
        try? file.truncate(atOffset: 0)
        try? file.write(contentsOf: lines)
    }
}

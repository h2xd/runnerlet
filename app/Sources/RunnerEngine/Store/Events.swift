import Foundation
import RunnerWire

/// Numbers that change whenever the app has something new to show. Each one
/// comes from an index, so reading them stays cheap however much history
/// there is.
struct StoreMarks: Sendable, Equatable {
    var newestJob: Int64 = 0
    var openJobs: Int64 = 0
    var newestFinish: Int64 = 0
    var finishedJobs: Int64 = 0
    var newestVMSample: Int64 = 0
    var newestHostSample: Int64 = 0
    var newestEvent: Int64 = 0
}

/// Whether a problem has been told, so that it is told once and not at every
/// look.
struct AlertState: Sendable, Equatable {
    var key: String
    var active = false
    var lastSentAt: Date?
}

private func event(_ row: Row) -> EventsPage.Event {
    // Kinds that only older engines wrote count as something about the engine.
    EventsPage.Event(id: row[0], at: row[1], kind: EventKind(rawValue: row[2]) ?? .lifecycle, text: row[3])
}

extension Store {
    func addEvent(_ kind: EventKind, _ text: String, at now: Date) throws {
        _ = try use { try $0.insert("INSERT INTO events (ts, kind, message) VALUES (?, ?, ?)", now, kind.rawValue, text) }
    }

    /// The newest first.
    func events(_ query: EventQuery = EventQuery(), limit: Int) throws -> [EventsPage.Event] {
        try use { database in
            var conditions = ["1"]
            var values: [(any SQLValue)?] = [limit]
            if let kinds = query.group?.kinds {
                conditions.append("kind IN (SELECT value FROM json_each(?2))")
                values.append(String(decoding: try JSONEncoder().encode(kinds), as: UTF8.self))
            }
            if let after = query.after {
                let at = try database.row("SELECT ts FROM events WHERE id = ?", after) { $0[0] as Int64 }.found()
                conditions.append("(ts, id) < (?\(values.count + 1), ?\(values.count + 2))")
                values += [at, after]
            }
            return try database.rows(
                "SELECT id, ts, kind, message FROM events WHERE \(conditions.joined(separator: " AND ")) ORDER BY ts DESC, id DESC LIMIT ?1",
                values: values, read: event)
        }
    }

    /// The events behind the one with this id, the oldest first.
    func events(after id: Int64, limit: Int) throws -> [EventsPage.Event] {
        try use { try $0.rows("SELECT id, ts, kind, message FROM events WHERE id > ? ORDER BY id LIMIT ?", id, limit, read: event) }
    }

    func newestEventID() throws -> Int64 {
        try use { try $0.row("SELECT coalesce(max(id), 0) FROM events") { $0[0] } }.found()
    }

    func forgetEvents(before date: Date) throws {
        _ = try use { try $0.run("DELETE FROM events WHERE ts < ?", date) }
    }

    /// The engine is the only one that writes. So while no row changed, the
    /// marks are the same, and nothing has to be read.
    func marks() throws -> StoreMarks {
        try use { database in
            let changes = database.changes
            if let marks = database.marks, marks.changes == changes { return marks.found }
            let found = try database.row("""
                SELECT (SELECT max(id) FROM jobs), (SELECT count(*) FROM jobs WHERE finished_at IS NULL),
                    (SELECT max(finished_at) FROM jobs), (SELECT count(finished_at) FROM jobs),
                    (SELECT max(ts) FROM vm_samples), (SELECT max(ts) FROM host_samples), (SELECT max(id) FROM events)
                """
            ) {
                StoreMarks(
                    newestJob: $0[0], openJobs: $0[1], newestFinish: $0[2], finishedJobs: $0[3], newestVMSample: $0[4],
                    newestHostSample: $0[5], newestEvent: $0[6])
            }.found()
            database.marks = (changes, found)
            return found
        }
    }

    func alertState(_ key: String) throws -> AlertState {
        try alertStates().first { $0.key == key } ?? AlertState(key: key)
    }

    func alertStates() throws -> [AlertState] {
        try use {
            try $0.rows("SELECT key, active, last_sent_at FROM alert_state ORDER BY key") { AlertState(key: $0[0], active: $0[1], lastSentAt: $0[2]) }
        }
    }

    func save(_ state: AlertState) throws {
        _ = try use {
            try $0.run("""
                INSERT INTO alert_state (key, active, last_sent_at) VALUES (?, ?, ?)
                ON CONFLICT (key) DO UPDATE SET active = excluded.active, last_sent_at = excluded.last_sent_at
                """, state.key, state.active, state.lastSentAt)
        }
    }

    /// Notes that the engine started, and returns the id of this run.
    func startRun(at now: Date) throws -> Int64 {
        try use { try $0.insert("INSERT INTO app_runs (started_at) VALUES (?)", now) }
    }

    func endRun(_ id: Int64, at now: Date) throws { try change("UPDATE app_runs SET ended_at = ? WHERE id = ?", now, id) }

    /// When the engine last started.
    func lastStart() throws -> Date? {
        try use { try $0.row("SELECT started_at FROM app_runs ORDER BY started_at DESC, id DESC LIMIT 1") { $0[0] } }
    }
}

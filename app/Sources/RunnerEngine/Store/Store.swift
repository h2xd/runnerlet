import Foundation
import SQLite3
import Synchronization

enum StoreError: Error {
    case notFound, duplicate
}

/// The history and the settings, in one SQLite file. A token's secret is
/// never in it.
///
/// Every method is one short read or write and may be called from anywhere.
/// Dates are stored as whole seconds.
final class Store: Sendable {
    private let database: Mutex<Database>

    /// Opens or creates the file and brings its tables up to date.
    init(path: String) throws {
        let opened = try Database(path: path)
        try opened.script("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;
            """)
        try Self.migrate(opened)
        database = Mutex(opened)
    }

    private static func migrate(_ database: Database) throws {
        try database.script("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at INTEGER NOT NULL)
            """)
        let done = Set(try database.rows("SELECT version FROM schema_migrations") { $0[0] as Int })
        for step in Migration.all where !done.contains(step.version) {
            try database.transaction {
                try database.script(step.sql)
                try database.run("INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, ?)", step.version, step.name, Date.now)
            }
        }
    }

    /// Writes a compact copy of the database at `source` to a new file. The
    /// data in `source` stays the same, so the engine that wrote it can still
    /// use it.
    ///
    /// It opens `source` for writing all the same. An engine that ends takes
    /// the two files next to its database away, and only a writer may make
    /// them again.
    static func copy(from source: String, to target: String) throws {
        try Database(path: source, mustExist: true).run("VACUUM INTO ?", target)
    }

    /// Moves all changes from the file next to the database into the database,
    /// so that it is whole without the other one.
    func mergeChanges() throws {
        let isBusy = try use { try $0.row("PRAGMA wal_checkpoint(TRUNCATE)") { $0[0] as Bool } }
        guard isBusy == false else { throw SQLiteError(code: SQLITE_BUSY, description: "somebody else uses the database") }
    }

    func use<T: Sendable>(_ work: (Database) throws -> T) throws -> T {
        try database.withLock { database in
            do {
                return try work(database)
            } catch let error as SQLiteError where error.isDuplicate {
                throw StoreError.duplicate
            }
        }
    }

    /// Runs a statement that has to change a row.
    func change(_ sql: String, _ values: (any SQLValue)?...) throws {
        guard try use({ try $0.run(sql, values: values) }) > 0 else { throw StoreError.notFound }
    }
}

extension Optional {
    /// The row, or the error that there is none.
    func found() throws(StoreError) -> Wrapped {
        guard let self else { throw .notFound }
        return self
    }
}

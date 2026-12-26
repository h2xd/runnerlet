import Foundation
import SQLite3

struct SQLiteError: Error, CustomStringConvertible {
    var code: Int32
    var description: String

    /// Whether a row with the same name or key is there already. The C header
    /// computes this code, so Swift does not see its name.
    var isDuplicate: Bool { code == SQLITE_CONSTRAINT | 8 << 8 }
}

/// One open SQLite file. Only the store uses it, one caller at a time.
///
/// Every statement is compiled once and kept, so `sql` has to come from a
/// small set of texts. Values go in as parameters, never into the text.
final class Database {
    let handle: OpaquePointer
    private var compiled: [String: OpaquePointer] = [:]
    /// Counts up with every row of the table `jobs` that changes.
    private(set) var jobChanges = 0
    /// What the store looks at every 2 seconds, and how many rows had changed
    /// in the whole file by then.
    var marks: (changes: Int64, found: StoreMarks)?
    var changes: Int64 { sqlite3_total_changes64(handle) }

    init(path: String, mustExist: Bool = false) throws {
        var opened: OpaquePointer?
        let mode = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_EXRESCODE
        let code = sqlite3_open_v2(path, &opened, mustExist ? mode : mode | SQLITE_OPEN_CREATE, nil)
        guard let opened else { throw SQLiteError(code: code, description: "no memory to open \(path)") }
        handle = opened
        guard code == SQLITE_OK else {
            defer { sqlite3_close_v2(opened) }
            throw SQLiteError(code: code, description: "\(path): \(String(cString: sqlite3_errmsg(opened)))")
        }
        sqlite3_busy_timeout(handle, 5000)
        // SQLite calls this from inside of a statement of this very database.
        sqlite3_update_hook(handle, { me, _, _, table, _ in
            guard let me, let table, strcmp(table, "jobs") == 0 else { return }
            Unmanaged<Database>.fromOpaque(me).takeUnretainedValue().jobChanges += 1
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    deinit {
        for statement in compiled.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    /// Runs a statement and returns how many rows it changed.
    @discardableResult
    func run(_ sql: String, _ values: (any SQLValue)?...) throws -> Int { try run(sql, values: values) }

    func run(_ sql: String, values: [(any SQLValue)?]) throws -> Int {
        try step(sql, values) { _ in }
        return Int(sqlite3_changes64(handle))
    }

    /// Runs an INSERT and returns the id of the new row.
    func insert(_ sql: String, _ values: (any SQLValue)?...) throws -> Int64 {
        try step(sql, values) { _ in }
        return sqlite3_last_insert_rowid(handle)
    }

    func rows<T>(_ sql: String, _ values: (any SQLValue)?..., read: (Row) throws -> T) throws -> [T] {
        try rows(sql, values: values, read: read)
    }

    func rows<T>(_ sql: String, values: [(any SQLValue)?], read: (Row) throws -> T) throws -> [T] {
        var found: [T] = []
        try step(sql, values) { found.append(try read($0)) }
        return found
    }

    /// The first row, or nil when there is none.
    func row<T>(_ sql: String, _ values: (any SQLValue)?..., read: (Row) throws -> T) throws -> T? {
        try rows(sql, values: values, read: read).first
    }

    /// Runs several statements that take no values.
    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw lastError() }
    }

    func transaction<T>(_ work: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try work()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    private func step(_ sql: String, _ values: [(any SQLValue)?], each: (Row) throws -> Void) throws {
        let statement = try compile(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (place, value) in values.enumerated() {
            let code = value?.bind(to: statement, at: Int32(place + 1)) ?? sqlite3_bind_null(statement, Int32(place + 1))
            guard code == SQLITE_OK else { throw lastError() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try each(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw lastError()
            }
        }
    }

    private func compile(_ sql: String) throws -> OpaquePointer {
        if let statement = compiled[sql] { return statement }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil) == SQLITE_OK, let statement else {
            throw lastError()
        }
        compiled[sql] = statement
        return statement
    }

    private func lastError() -> SQLiteError {
        SQLiteError(code: sqlite3_extended_errcode(handle), description: String(cString: sqlite3_errmsg(handle)))
    }
}

/// The row that a statement stands on. It is only good inside of `read`.
struct Row {
    fileprivate let statement: OpaquePointer

    subscript<T: SQLValue>(_ column: Int32) -> T { T(statement, column) }

    subscript<T: SQLValue>(_ column: Int32) -> T? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : T(statement, column)
    }
}

protocol SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32
    init(_ statement: OpaquePointer, _ column: Int32)
}

extension Int64: SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32 { sqlite3_bind_int64(statement, place, self) }
    init(_ statement: OpaquePointer, _ column: Int32) { self = sqlite3_column_int64(statement, column) }
}

extension Int: SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32 { Int64(self).bind(to: statement, at: place) }
    init(_ statement: OpaquePointer, _ column: Int32) { self.init(sqlite3_column_int64(statement, column)) }
}

extension Bool: SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32 { sqlite3_bind_int64(statement, place, self ? 1 : 0) }
    init(_ statement: OpaquePointer, _ column: Int32) { self = sqlite3_column_int64(statement, column) != 0 }
}

extension Double: SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32 { sqlite3_bind_double(statement, place, self) }
    init(_ statement: OpaquePointer, _ column: Int32) { self = sqlite3_column_double(statement, column) }
}

extension String: SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32 {
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        return sqlite3_bind_text(statement, place, self, Int32(utf8.count), copied)
    }
    init(_ statement: OpaquePointer, _ column: Int32) {
        self = sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }
}

/// A date is a whole number of seconds since 1970.
extension Date: SQLValue {
    func bind(to statement: OpaquePointer, at place: Int32) -> Int32 {
        sqlite3_bind_int64(statement, place, Int64(timeIntervalSince1970.rounded(.down)))
    }
    init(_ statement: OpaquePointer, _ column: Int32) {
        self.init(timeIntervalSince1970: Double(sqlite3_column_int64(statement, column)))
    }
}

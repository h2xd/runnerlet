import Foundation
import RunnerWire

/// A phone with what it takes to send it messages. That is no secret of the
/// user: who has it can only send to this phone. So it is in the database and
/// not in the keychain, and a message gets out also when macOS keeps the
/// keychain closed.
struct PhoneRow: Sendable, Equatable, Identifiable {
    var id: Int64
    var addedAt: Date
    var pass: PhonePass
}

extension PhoneRow {
    fileprivate static let columns = "id, added_at, name, page, endpoint, p256dh, auth, signing_key"

    fileprivate init(_ row: Row) throws {
        guard let page = URL(string: row[3]), let endpoint = URL(string: row[4]) else { throw StoreError.notFound }
        (id, addedAt) = (row[0], row[1])
        pass = PhonePass(name: row[2], page: page, endpoint: endpoint, p256dh: row[5], auth: row[6], key: row[7])
    }
}

extension Store {
    /// The same phone is never there twice.
    func addPhone(_ pass: PhonePass, at now: Date) throws {
        let pass = try pass.checked()
        _ = try use {
            try $0.run("""
                INSERT INTO phones (name, page, endpoint, p256dh, auth, signing_key, added_at) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (endpoint) DO UPDATE SET name = excluded.name, page = excluded.page, p256dh = excluded.p256dh,
                    auth = excluded.auth, signing_key = excluded.signing_key
                """, pass.name, pass.page.absoluteString, pass.endpoint.absoluteString, pass.p256dh, pass.auth, pass.key, now)
        }
    }

    func removePhone(_ id: PhoneRow.ID) throws { try change("DELETE FROM phones WHERE id = ?", id) }

    func phone(_ id: PhoneRow.ID) throws -> PhoneRow {
        try use { try $0.row("SELECT \(PhoneRow.columns) FROM phones WHERE id = ?", id, read: PhoneRow.init) }.found()
    }

    func phones() throws -> [PhoneRow] {
        try use { try $0.rows("SELECT \(PhoneRow.columns) FROM phones ORDER BY id", read: PhoneRow.init) }
    }
}

import Foundation
import RunnerWire

/// What is known about a GitHub token, apart from its secret.
struct TokenRow: Sendable, Equatable, Identifiable {
    var id: Int64
    var name: String
    var expiresAt: Date?
    var checkedAt: Date?
    var status: Token.Status
    /// Where its secret is in the vault. Nil when it was never there.
    var vaultKey: String?
    /// When the user last gave a secret for it.
    var savedAt: Date
}

extension TokenRow {
    fileprivate static let columns = "id, name, expires_at, last_checked_at, last_status, vault_key, saved_at"

    fileprivate init(_ row: Row) {
        (id, name, expiresAt, checkedAt) = (row[0], row[1], row[2], row[3])
        status = Token.Status(rawValue: row[4]) ?? .unchecked
        (vaultKey, savedAt) = (row[5], row[6])
    }
}

/// A repository that the engine takes jobs from.
struct RepoRow: Sendable, Equatable, Identifiable {
    var id: Int64
    var owner: String
    var name: String
    /// Without one it gets no jobs.
    var tokenID: Int64?
    /// What its jobs start from.
    var imageID: Int64
    var label: String
    /// How long its running jobs may go on when the engine stops.
    var drainWait: Duration
    var enabled: Bool
    /// The user put away the note that it is public.
    var acceptsPublic = false

    var fullName: String { "\(owner)/\(name)" }
    var takesJobs: Bool { enabled && tokenID != nil }
    /// What to say when GitHub knows no such repository.
    var notFound: String { GitHubError.noRepo(fullName).reason }

    var settings: RepoSettings {
        RepoSettings(
            owner: owner, name: name, label: label, tokenId: tokenID ?? 0, imageId: imageID,
            drainMinutes: Int(drainWait.components.seconds / 60), enabled: enabled)
    }
}

extension RepoRow {
    fileprivate static let columns = "id, owner, name, token_id, image_id, label, drain_wait_seconds, enabled, accepts_public"

    fileprivate init(_ row: Row) {
        (id, owner, name, tokenID, imageID, label) = (row[0], row[1], row[2], row[3], row[4], row[5])
        (drainWait, enabled, acceptsPublic) = (.seconds(row[6] as Int64), row[7], row[8])
    }
}

extension Store {
    func addToken(name: String, at now: Date) throws -> Int64 {
        let name = try TokenName.checked(name)
        return try use { try $0.insert("INSERT INTO tokens (name, created_at, saved_at) VALUES (?, ?, ?)", name, now, now) }
    }

    /// Notes where the new secret of a token is. What GitHub said was about
    /// the one before.
    func saveSecret(ofToken id: Int64, key: String, at now: Date) throws {
        try change(
            "UPDATE tokens SET vault_key = ?, saved_at = ?, expires_at = NULL, last_checked_at = NULL, last_status = ? WHERE id = ?",
            key, now, Token.Status.unchecked.rawValue, id)
    }

    /// Notes where the secret of an older install is. What GitHub said about it
    /// still counts.
    func adoptSecret(ofToken id: Int64, key: String, savedAt: Date) throws {
        try change("UPDATE tokens SET vault_key = ?, saved_at = ? WHERE id = ?", key, savedAt, id)
    }

    /// The keys of all tokens in a database that no engine uses. Changes
    /// nothing, also when an older engine wrote it.
    static func vaultKeys(at path: String) throws -> [String] {
        let database = try Database(path: path, mustExist: true)
        let hasKeys = try database.row("SELECT 1 FROM pragma_table_info('tokens') WHERE name = 'vault_key'") { $0[0] as Int } != nil
        return hasKeys ? try database.rows("SELECT vault_key FROM tokens WHERE vault_key IS NOT NULL") { $0[0] } : []
    }

    /// Notes that the same secret has another key.
    func moveSecret(ofToken id: Int64, to key: String) throws { try change("UPDATE tokens SET vault_key = ? WHERE id = ?", key, id) }

    /// Notes what GitHub said about a token. Without `expiresAt`, the stored
    /// one stays.
    func noteCheck(ofToken id: Int64, at now: Date, _ status: Token.Status, expiresAt: Date? = nil) throws {
        try change(
            "UPDATE tokens SET last_checked_at = ?, last_status = ?, expires_at = coalesce(?, expires_at) WHERE id = ?",
            now, status.rawValue, expiresAt, id)
    }

    /// The repositories that had the token have none after this.
    func deleteToken(_ id: Int64) throws { try change("DELETE FROM tokens WHERE id = ?", id) }

    func token(_ id: Int64) throws -> TokenRow {
        try use { try $0.row("SELECT \(TokenRow.columns) FROM tokens WHERE id = ?", id, read: TokenRow.init) }.found()
    }

    func tokens() throws -> [TokenRow] {
        try use { try $0.rows("SELECT \(TokenRow.columns) FROM tokens ORDER BY name", read: TokenRow.init) }
    }

    func addRepo(_ settings: RepoSettings, at now: Date) throws -> Int64 {
        let repo = try settings.checked()
        return try use { database in
            try Self.checkLinks(of: repo, in: database)
            return try database.insert("""
                INSERT INTO repos (owner, name, token_id, image_id, label, drain_wait_seconds, enabled, created_at)
                VALUES (?, ?, nullif(?, 0), ?, ?, ?, ?, ?)
                """, repo.owner, repo.name, repo.tokenId, repo.imageId, repo.label, repo.drainMinutes * 60, repo.enabled, now)
        }
    }

    func updateRepo(_ id: Int64, _ settings: RepoSettings) throws {
        let repo = try settings.checked()
        let changed = try use { database in
            try Self.checkLinks(of: repo, in: database)
            return try database.run("""
                UPDATE repos SET owner = ?1, name = ?2, token_id = nullif(?3, 0), image_id = ?4, label = ?5, drain_wait_seconds = ?6, enabled = ?7,
                    approval_since = CASE WHEN (owner, name) = (?1, ?2) THEN approval_since END
                WHERE id = ?8
                """, repo.owner, repo.name, repo.tokenId, repo.imageId, repo.label, repo.drainMinutes * 60, repo.enabled, id)
        }
        guard changed > 0 else { throw StoreError.notFound }
    }

    private static func checkLinks(of repo: RepoSettings, in database: Database) throws {
        if repo.tokenId != 0, try database.row("SELECT 1 FROM tokens WHERE id = ?", repo.tokenId, read: { $0[0] as Int }) == nil {
            throw Invalid("Pick a token from the list.")
        }
        if try database.row("SELECT 1 FROM images WHERE id = ?", repo.imageId, read: { $0[0] as Int }) == nil {
            throw Invalid("Pick an image from the list.")
        }
    }

    func acceptPublic(_ id: Int64) throws { try change("UPDATE repos SET accepts_public = 1 WHERE id = ?", id) }

    /// Notes whether GitHub asks a maintainer before every run from outside, and
    /// returns since when that is known. Nil when it does not ask.
    @discardableResult
    func noteApproval(in id: Int64, isAsked: Bool, at now: Date) throws -> Date? {
        try use { database in
            if isAsked {
                try database.run("UPDATE repos SET approval_since = ? WHERE id = ? AND approval_since IS NULL", now, id)
            } else {
                try database.run("UPDATE repos SET approval_since = NULL WHERE id = ? AND approval_since IS NOT NULL", id)
            }
            return try database.row("SELECT approval_since FROM repos WHERE id = ?", id) { $0[0] as Date? } ?? nil
        }
    }

    /// Its jobs go with it.
    func deleteRepo(_ id: Int64) throws { try change("DELETE FROM repos WHERE id = ?", id) }

    func repo(_ id: Int64) throws -> RepoRow {
        try use { try $0.row("SELECT \(RepoRow.columns) FROM repos WHERE id = ?", id, read: RepoRow.init) }.found()
    }

    /// The oldest first, which is the order in which they take turns.
    func repos() throws -> [RepoRow] {
        try use { try $0.rows("SELECT \(RepoRow.columns) FROM repos ORDER BY id", read: RepoRow.init) }
    }
}

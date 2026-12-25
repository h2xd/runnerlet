import Foundation
import RunnerWire

/// An image that jobs can start from: the one of their repository, or the one
/// that their workflow asks for by name.
struct ImageRow: Sendable, Equatable, Identifiable {
    var id: Int64
    var recipe: ImageRecipe
    /// What the container tool calls the built image.
    var tag: String
    /// When the recipe last changed. A new name does not count.
    var changedAt: Date

    var name: String { recipe.name }
}

extension ImageRow {
    fileprivate static let columns = "id, name, base_image, runner_version, packages, tag, changed_at"

    fileprivate init(_ row: Row) throws {
        let packages = try JSONDecoder().decode([String].self, from: Data((row[4] as String).utf8))
        recipe = ImageRecipe(name: row[1], baseImage: row[2], runnerVersion: row[3], extraPackages: packages)
        (id, tag, changedAt) = (row[0], row[5], row[6])
    }
}

typealias Build = ImageList.Build

extension Build {
    fileprivate static let columns = "id, image_id, started_at, finished_at, status, runner_version, base_image"

    fileprivate init(_ row: Row) {
        self.init(
            id: row[0], imageId: row[1], startedAt: row[2], finishedAt: row[3], status: Status(rawValue: row[4]) ?? .failed,
            runnerVersion: row[5], baseImage: row[6])
    }
}

extension ImageRecipe {
    fileprivate func packageList() throws -> String {
        String(decoding: try JSONEncoder().encode(extraPackages), as: UTF8.self)
    }
}

extension Store {
    func addImage(_ recipe: ImageRecipe, at now: Date) throws -> Int64 {
        let recipe = try recipe.checked()
        let packages = try recipe.packageList()
        return try use { database in
            try database.transaction {
                let id = try database.insert(
                    "INSERT INTO images (name, base_image, runner_version, packages, changed_at) VALUES (?, ?, ?, ?, ?)",
                    recipe.name, recipe.baseImage, recipe.runnerVersion, packages, now)
                try database.run("UPDATE images SET tag = 'gh-runner-image:' || id WHERE id = ?", id)
                return id
            }
        }
    }

    func updateImage(_ id: Int64, _ recipe: ImageRecipe, at now: Date) throws {
        let recipe = try recipe.checked()
        try change("""
            UPDATE images SET
                changed_at = CASE WHEN base_image = ?1 AND runner_version = ?2 AND packages = ?3 THEN changed_at ELSE ?4 END,
                base_image = ?1, runner_version = ?2, packages = ?3, name = ?5 WHERE id = ?6
            """, recipe.baseImage, recipe.runnerVersion, try recipe.packageList(), now, recipe.name, id)
    }

    /// Its builds go with it. It fails while a repository has the image.
    func deleteImage(_ id: Int64) throws { try change("DELETE FROM images WHERE id = ?", id) }

    func image(_ id: Int64) throws -> ImageRow {
        try use { try $0.row("SELECT \(ImageRow.columns) FROM images WHERE id = ?", id, read: ImageRow.init) }.found()
    }

    /// The oldest first. There is always one.
    func images() throws -> [ImageRow] {
        try use { try $0.rows("SELECT \(ImageRow.columns) FROM images ORDER BY id", read: ImageRow.init) }
    }

    func startBuild(of image: ImageRow, at now: Date) throws -> Int64 {
        try use {
            try $0.insert(
                "INSERT INTO builds (image_id, started_at, status, runner_version, base_image) VALUES (?, ?, ?, ?, ?)",
                image.id, now, Build.Status.running.rawValue, image.recipe.runnerVersion, image.recipe.baseImage)
        }
    }

    /// Notes which version "the newest" turned out to be.
    func noteRunnerVersion(_ version: String, ofBuild id: Int64) throws {
        try change("UPDATE builds SET runner_version = ? WHERE id = ?", version, id)
    }

    func saveLog(_ log: String, ofBuild id: Int64) throws { try change("UPDATE builds SET log = ? WHERE id = ?", log, id) }

    func finishBuild(_ id: Int64, at end: Date, _ status: Build.Status, digest: String = "", log: String) throws {
        try change("UPDATE builds SET finished_at = ?, status = ?, digest = ?, log = ? WHERE id = ?", end, status.rawValue, digest, log, id)
    }

    /// Ends the builds that a crash left running, with a last line in their
    /// log.
    func failOpenBuilds(at now: Date, note: String) throws {
        _ = try use {
            try $0.run(
                "UPDATE builds SET status = ?, finished_at = ?, log = log || ? WHERE status = ?",
                Build.Status.failed.rawValue, now, note, Build.Status.running.rawValue)
        }
    }

    func buildLog(_ id: Int64) throws -> (text: String, done: Bool) {
        try use {
            try $0.row("SELECT log, status <> ? FROM builds WHERE id = ?", Build.Status.running.rawValue, id) { (text: $0[0], done: $0[1]) }
        }.found()
    }

    /// The newest builds of all images, the newest first.
    func builds(limit: Int) throws -> [Build] {
        try use { try $0.rows("SELECT \(Build.columns) FROM builds ORDER BY started_at DESC, id DESC LIMIT ?", limit, read: Build.init) }
    }

    func lastBuild(of imageID: Int64) throws -> Build? {
        try use {
            try $0.row("SELECT \(Build.columns) FROM builds WHERE image_id = ? ORDER BY started_at DESC, id DESC LIMIT 1", imageID, read: Build.init)
        }
    }

    func lastGoodBuild(of imageID: Int64) throws -> Build? {
        try use {
            try $0.row("""
                SELECT \(Build.columns) FROM builds WHERE image_id = ? AND status = ? ORDER BY finished_at DESC, id DESC LIMIT 1
                """, imageID, Build.Status.ok.rawValue, read: Build.init)
        }
    }
}

import Foundation
import RunnerWire

private let recentBuilds = 12
private let maxLogBytes = 64 << 10
private let gone = "This image does not exist any more."

extension Answers {
    func imageList() async throws -> ImageList {
        let states: [ImageState]
        var isCertain = true
        do {
            states = try await images.states()
        } catch let error as ContainerError {
            // The app has its own row about the tool. The images still show.
            Log.warning("image status: \(error.reason)")
            (states, isCertain) = (try await images.statesInHistory(), false)
        }
        let repos = try store.repos()
        let rows = try store.images().map { row in
            let state = states.first { $0.id == row.id }
            return RunnerImage(
                id: row.id, recipe: row.recipe, usedBy: repos.filter { $0.imageID == row.id }.map(\.fullName),
                built: state?.built ?? false, builtAt: state?.builtAt, changed: state?.changed ?? false, building: state?.building ?? false,
                lastBuildId: state?.lastBuildID, lastFailed: state?.lastFailed ?? false)
        }
        return ImageList(images: rows, builds: try store.builds(limit: recentBuilds), isCertain: isCertain)
    }

    func addImage(_ recipe: ImageRecipe) async throws -> Entry {
        let id: Int64
        do {
            id = try store.addImage(recipe, at: clock.now)
        } catch StoreError.duplicate {
            throw Refusal("Another image has this name.")
        }
        note("added the image \(try store.image(id).name)")
        await changes.publish([.build])
        return Entry(id: id)
    }

    func updateImage(_ id: RunnerImage.ID, _ recipe: ImageRecipe) async throws -> Entry {
        do {
            try store.updateImage(id, recipe, at: clock.now)
        } catch StoreError.notFound {
            throw Refusal(gone)
        } catch StoreError.duplicate {
            throw Refusal("Another image has this name.")
        }
        note("changed the image \(try store.image(id).name)")
        await changes.publish([.build])
        return Entry(id: id)
    }

    func deleteImage(_ id: RunnerImage.ID) async throws -> Done {
        let users = try names { $0.imageID == id }
        guard users.isEmpty else {
            throw Refusal("This image is in use by \(users.joined(separator: ", ")). Pick another image there first.")
        }
        let all = try store.images()
        guard let image = all.first(where: { $0.id == id }) else { throw Refusal(gone) }
        guard all.count > 1 else { throw Refusal("The runner needs one image. Change this one, or add another first.") }
        do {
            try await images.delete(id)
        } catch BuildError.alreadyBuilding {
            throw Refusal("This image is being built. Wait until the build ends.")
        } catch StoreError.notFound {
            throw Refusal(gone)
        }
        note("deleted the image \(image.name)")
        await changes.publish([.build])
        return Done(message: "Deleted the image \(image.name).")
    }

    func build(image id: RunnerImage.ID) async throws -> Entry {
        do {
            return Entry(id: try await images.startBuild(of: id))
        } catch BuildError.alreadyBuilding {
            throw Refusal("A build runs already. Wait until it ends.")
        } catch StoreError.notFound {
            throw Refusal(gone)
        }
    }

    func stopBuild() async -> Done {
        await images.stopBuild()
        await changes.publish([.build])
        return Done(message: "Stopped the build. Jobs start again.")
    }

    /// The end of the log, when it is long.
    func buildLog(_ id: ImageList.Build.ID) async throws -> BuildLog {
        let log: (text: String, done: Bool)
        do {
            log = try await images.log(of: id)
        } catch StoreError.notFound {
            throw Refusal("This build has no log.")
        }
        guard log.text.utf8.count > maxLogBytes else { return BuildLog(text: log.text, done: log.done, truncated: false) }
        // Not in the middle of a character.
        let tail = log.text.utf8.suffix(maxLogBytes).drop { $0 & 0xC0 == 0x80 }
        return BuildLog(text: String(decoding: tail, as: UTF8.self), done: log.done, truncated: true)
    }
}

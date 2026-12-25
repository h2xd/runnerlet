import RunnerKit
import RunnerWire
import SwiftUI

/// The images that jobs start from: what is in each of them, and building
/// them.
struct ImagesPage: View {
    let link: MachineLink
    @State private var edited: ImageDraft?
    @State private var shownLog: ShownLog?
    @State private var showsAllBuilds = false
    /// Counts the saves, so that the list loads again.
    @State private var version = 0
    /// How the last click on Stop went. The button may be gone by then.
    @State private var note: Note?

    var body: some View {
        FromRunner(link: link, call: .images, topics: [.build, .state], version: version, isPage: true) { list in
            let isBuilding = list.images.contains(where: \.building)
            // The row of an image says itself that it is not built.
            let unknown = link.snapshot?.problems.filter { $0.kind == .imageUnknown } ?? []
            let first = list.isCertain && !isBuilding && !list.images.contains(where: \.built) ? list.images.max { $0.usedBy.count < $1.usedBy.count } : nil
            Form {
                Group {
                    if !list.isCertain {
                        Section {
                            let words = "Apple’s container tool does not answer, so nobody knows which images are built."
                            NoteRow(note: Note(text: words, isProblem: true, remedy: .containers)) { Button("Try Again") { version += 1 } }
                        }
                    } else if let first {
                        Section { firstBuild(first).padding(.vertical, 4) }
                    }
                    if let note { Section { NoteRow(note: note) } }
                    if !unknown.isEmpty {
                        Section {
                            ForEach(unknown) { problem in
                                NoteRow(note: Note(text: problem.text, isProblem: true)) { Button("Add Image…") { edited = .next(after: list.images) } }
                            }
                        }
                    }
                    Section {
                        ForEach(list.images) { row($0, in: list, isBuilding: isBuilding, isFirst: $0.id == first?.id) }
                        AddButton("Add Image…") { edited = .next(after: list.images) }
                    } footer: {
                        Text("A job starts from the image of its repository. A workflow asks for another one with its name in “runs-on”, such as \(link.label(for: example(list.images)).inOneLine). Each image is built again every week and after a change, when no job runs.")
                    }
                    if !list.builds.isEmpty {
                        Section("Last builds") {
                            ForEach(list.builds.prefix(showsAllBuilds ? list.builds.count : 5)) { build in row(build, of: list.images.first { $0.id == build.imageId }) }
                            if list.builds.count > 5, !showsAllBuilds { Button("Show All \(list.builds.count)") { showsAllBuilds = true } }
                        }
                    }
                }
                .disabled(!link.isOnline)
            }
            .formStyle(.grouped)
            .sheet(item: $edited) { ImageSheet(link: link, draft: $0, canBuild: !isBuilding) { version += 1 } }
            .sheet(item: $shownLog) { LogSheet(link: link, shown: $0) }
        }
    }

    private func example(_ images: [RunnerImage]) -> String { images.dropFirst().first?.recipe.name ?? "node" }

    /// What to do on a new runner. The image that most repositories have goes
    /// first.
    private func firstBuild(_ image: RunnerImage) -> some View {
        Notice(title: "No image is built yet", detail: "Jobs start from an image with everything they need. Building one takes a few minutes.") {
            IconTile(icon: .images, size: 38)
        } actions: {
            buildButton("Build “\(image.recipe.name)”", image).buttonStyle(.borderedProminent)
        }
    }

    /// - Parameter isFirst: Whether the notice above builds this one.
    private func row(_ image: RunnerImage, in list: ImageList, isBuilding: Bool, isFirst: Bool) -> some View {
        HStack(spacing: 12) {
            ImageSign(image: image, isCertain: list.isCertain).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(image.recipe.name).font(.body).lineLimit(1)
                Text(image.recipe.contents).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(image.recipe.contents)
                Text(list.isCertain || image.building ? image.words : "Nobody knows whether it is built").font(.subheadline).foregroundStyle(image.lastFailed && !image.building ? Color.failed : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if image.building || image.lastFailed, let build = image.lastBuildId {
                Button("Show Log") { shownLog = ShownLog(id: build, image: image.recipe.name, startedAt: list.builds.first { $0.id == build }?.startedAt) }
            }
            if image.building {
                StopBuildButton(link: link) { note = $0 }
            } else if !isFirst {
                let button = buildButton(image.lastFailed ? "Try Again" : image.built ? "Rebuild" : "Build", image).disabled(isBuilding)
                    .help(isBuilding ? "One image is built at a time." : "Builds it now. New jobs wait until it is done.")
                if list.isCertain, !image.built, !image.usedBy.isEmpty { button.buttonStyle(.borderedProminent) } else { button }
            }
            Button("Edit…") { edited = ImageDraft(image: image, recipe: image.recipe) }
        }
        .buttonStyle(.bordered).controlSize(.small)
    }

    private func buildButton(_ title: String, _ image: RunnerImage) -> some View {
        ActionButton(title: title) {
            note = nil
            _ = try await link.ask(.build(image: image.id))
            return nil
        }
    }

    private func row(_ build: ImageList.Build, of image: RunnerImage?) -> some View {
        HStack(spacing: 12) {
            ResultIcon(result: build.status.result).font(.system(size: 17)).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(image?.recipe.name ?? build.baseImage).lineLimit(1)
                Text([build.status == .stopped ? "Stopped" : "", Format.day(build.startedAt),
                      build.runnerVersion.isEmpty ? "newest runner" : "runner \(build.runnerVersion)"].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let end = build.finishedAt { Text(Format.duration(end.timeIntervalSince(build.startedAt))).foregroundStyle(.secondary).monospacedDigit() }
            Button("Show Log") { shownLog = ShownLog(id: build.id, image: image?.recipe.name ?? build.baseImage, startedAt: build.startedAt) }.buttonStyle(.bordered).controlSize(.small)
        }
    }
}

/// Ends the build that runs, for example because it hangs.
struct StopBuildButton: View {
    let link: MachineLink
    /// Takes the answer, as the button goes away with the build.
    var tell: (Note?) -> Void

    var body: some View {
        ActionButton(title: "Stop", tell: tell) { Note(try await link.ask(.stopBuild)) }
            .help("Ends the build. Jobs go on with the last image that was built.")
    }
}

private extension ImageList.Build.Status {
    var result: JobResult {
        switch self {
        case .running: .running
        case .ok: .success
        case .failed: .failure
        case .stopped: .stopped
        }
    }
}

/// Whether jobs can start from an image.
struct ImageSign: View {
    var image: RunnerImage
    /// Whether the container tool said what is there.
    var isCertain = true

    var body: some View {
        if image.building { ResultIcon(result: .running).font(.system(size: 17)) } else {
            let (symbol, color): (String, Color) = !isCertain ? ("questionmark.circle.fill", .secondary) : image.lastFailed ? ("xmark.circle.fill", .failed) : image.built ? ("checkmark.circle.fill", .passed) : ("circle.dashed", .secondary)
            Image(systemName: symbol).font(.system(size: 17)).symbolRenderingMode(.hierarchical).foregroundStyle(color)
        }
    }
}

private extension RunnerImage {
    var words: String {
        if building { return built ? "Building a new one. Running jobs go on, new jobs wait." : "Building. Its first jobs start when it is done." }
        if lastFailed { return built ? "The last build failed. Jobs go on with the one from \(builtAt.map { Format.ago($0) } ?? "before")." : "The build failed. The log says why." }
        guard built else { return usedBy.isEmpty ? "Not built yet" : "Not built yet. Jobs of \(users) wait for it." }
        if changed { return "Changed since the last build. It is built again when no job runs." }
        let age = builtAt.map { "Built \(Format.ago($0))" } ?? "Built"
        return usedBy.isEmpty ? "\(age), for workflows that ask for it" : "\(age), used by \(users)"
    }

    private var users: String {
        let names = usedBy.map(\.repoName)
        return names.count <= 2 ? names.joined(separator: " and ") : "\(names.count) repositories"
    }
}

private extension ImageRecipe {
    var contents: String { extraPackages.isEmpty ? baseImage : "\(baseImage) with \(extraPackages.joined(separator: ", "))" }

    var packages: String {
        get { extraPackages.joined(separator: " ") }
        set { extraPackages = newValue.split { $0.isWhitespace || $0 == "," }.map(String.init) }
    }

    /// Whether the two make the same image.
    func builds(like other: ImageRecipe) -> Bool {
        (baseImage, runnerVersion, extraPackages) == (other.baseImage, other.runnerVersion, other.extraPackages)
    }
}

extension MachineLink {
    /// What a workflow writes behind `runs-on` to start from an image.
    func label(for image: String) -> String { "\(snapshot?.label ?? "mac-mini")-\(image)" }
}

// MARK: Sheets

struct ImageDraft: Identifiable {
    /// Nil for a new one.
    var image: RunnerImage?
    var recipe: ImageRecipe
    var id: Int64? { image?.id }

    /// A new image, filled with the first common choice that is not there.
    static func next(after images: [RunnerImage]) -> ImageDraft {
        let start = ImageChoice.all.first { choice in !images.contains { $0.recipe.name == choice.name } }
        return ImageDraft(recipe: ImageRecipe(name: start?.name ?? "", baseImage: start?.base ?? ""))
    }
}

/// A public base image for a language, with a version for Apple silicon.
struct ImageChoice {
    var title: String
    var name: String
    var base: String

    static let all = [
        ImageChoice(title: "Ubuntu", name: "ubuntu", base: "ubuntu:24.04"),
        ImageChoice(title: "Node.js", name: "node", base: "node:24-bookworm"),
        ImageChoice(title: "Python", name: "python", base: "python:3.14-bookworm"),
        ImageChoice(title: "Go", name: "go", base: "golang:1.26-bookworm"),
        ImageChoice(title: "Rust", name: "rust", base: "rust:1-bookworm"),
        ImageChoice(title: "Java", name: "java", base: "eclipse-temurin:25-jdk-noble"),
    ]
}

struct ImageSheet: View {
    let link: MachineLink
    @State var draft: ImageDraft
    /// Whether no other build runs.
    let canBuild: Bool
    let onChange: () -> Void
    /// As typed. The recipe has no space at the end, so it cannot stand in the field.
    @State private var packages: String?

    var body: some View {
        EditSheet(
            icon: .images, title: draft.image == nil ? "Add Image" : "Image “\(draft.image?.recipe.name ?? "")”",
            detail: "What the VM of a job starts from.",
            canSave: !draft.recipe.name.isEmpty && !draft.recipe.baseImage.isEmpty,
            saveTitle: buildsNext ? "Save and Build" : "Save",
            save: {
                let saved = try await link.ask(draft.id.map { .updateImage($0, draft.recipe) } ?? .addImage(draft.recipe))
                // The image is saved. When its build does not start, the page
                // shows that, with the button to try again.
                if buildsNext { _ = try? await link.ask(.build(image: saved.id)) }
                onChange()
            },
            delete: draft.id.map { id in
                {
                    _ = try await link.ask(.deleteImage(id))
                    onChange()
                }
            },
            deleteQuestion: "Delete the image “\(draft.image?.recipe.name ?? "")”? Workflows that ask for it no longer run here."
        ) {
            SheetForm { fields }
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            if draft.image == nil {
                Picker("Start with", selection: choice) {
                    ForEach(ImageChoice.all, id: \.name) { Text($0.title).tag($0.name) }
                    Divider()
                    Text("Something else").tag("")
                }
            }
            SettingRow("Name", "Short, in small letters.") { InputField(title: "Name", prompt: "for example node", text: $draft.recipe.name) }
            if let old = draft.image?.recipe.name, old != draft.recipe.name {
                DoubtRow("Workflows that ask for \(link.label(for: old).inOneLine) need the new name.")
            }
            SettingRow("Base image", "Made from Debian or Ubuntu.") {
                InputField(title: "Base image", prompt: "for example ubuntu:24.04", text: $draft.recipe.baseImage)
            }
            SettingRow("More packages", "From apt, with a space between two.") {
                InputField(title: "More packages", prompt: "for example zip", text: Binding(get: { packages ?? draft.recipe.packages }, set: { (packages, draft.recipe.packages) = ($0, $0) }))
            }
            SettingRow("Runner version", "Leave it empty for the newest.") {
                InputField(title: "Runner version", prompt: "newest", text: $draft.recipe.runnerVersion)
            }
            if !draft.recipe.name.isEmpty {
                let label = link.label(for: draft.recipe.name)
                SettingRow("Use it in one workflow", "In any repository") {
                    SnippetButton(title: "runs-on: \(label)", snippet: .runsOn(label)).buttonStyle(.bordered).controlSize(.small).lineLimit(1)
                }
            }
        }
    }

    /// Whether what is on the Mac does not have what the sheet says.
    private var buildsNext: Bool {
        guard canBuild else { return false }
        guard let image = draft.image else { return true }
        return !image.built || image.changed || !image.recipe.builds(like: draft.recipe)
    }

    private var choice: Binding<String> {
        Binding {
            ImageChoice.all.first { $0.base == draft.recipe.baseImage }?.name ?? ""
        } set: { name in
            let next = ImageChoice.all.first { $0.name == name }
            if draft.recipe.name.isEmpty || ImageChoice.all.contains(where: { $0.name == draft.recipe.name }) { draft.recipe.name = name }
            draft.recipe.baseImage = next?.base ?? ""
        }
    }
}

/// A build whose log the user wants to see.
struct ShownLog: Identifiable {
    var id: Int64
    /// The name of the image.
    var image: String
    var startedAt: Date?
}

/// The log of one build. It grows while the build runs.
struct LogSheet: View {
    let link: MachineLink
    let shown: ShownLog
    @Environment(\.dismiss) private var dismiss
    @State private var log: BuildLog?
    @State private var problem: Note?
    @State private var isCopied = false

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(icon: .file, title: "Build of \(shown.image)", detail: log?.done == false ? "It goes on. New lines show up at the end." : shown.startedAt.map { "Started \(Format.day($0))" } ?? "What the build wrote.")
            Divider()
            if let problem { NoteRow(note: problem).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
            ScrollView {
                Text(text).font(.system(size: 11, design: .monospaced)).lineSpacing(2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 14)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .background(Color.code, in: .rect)
            Divider()
            HStack(spacing: 8) {
                if log?.done == false {
                    ProgressView().controlSize(.small)
                    Text("Building…").font(.subheadline).foregroundStyle(.secondary)
                    StopBuildButton(link: link) { if $0?.isProblem == true { problem = $0 } }
                }
                Spacer()
                Button(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    Clipboard.put(text)
                    isCopied = true
                }
                .labelStyle(.titleAndIcon).disabled(log?.text.isEmpty != false).fades($isCopied)
                Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 720, height: 500)
        .buttonBorderShape(.capsule)
        .task {
            while !Task.isCancelled, log?.done != true {
                do throws(RequestError) {
                    log = try await link.ask(.buildLog(shown.id))
                    problem = nil
                } catch {
                    problem = Note(notLoaded: error)
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private var text: String {
        guard let log else { return "" }
        if log.text.isEmpty { return log.done ? "This build has no log." : "Starting…" }
        return (log.truncated ? "The start of the log is cut off.\n…\n" : "") + log.text
    }
}

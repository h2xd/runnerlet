import Foundation
import Observation
import RunnerKit
import RunnerWire

/// The pages of the window.
public enum Page: String, Codable, CaseIterable, Identifiable, Sendable {
    case overview, jobs, activity
    case repos, images, limits, pause, alerts
    case general, menuBar, widgets, machines, about
    public var id: Self { self }
}

/// Where the window is: a page, or on the Jobs page one job or the jobs of
/// one repository.
public struct Place: Codable, Hashable, Sendable {
    public var page: Page
    public var job: Job.ID?
    public var repo: RepoStatus.ID?
    public init(_ page: Page, job: Job.ID? = nil, repo: RepoStatus.ID? = nil) { (self.page, self.job, self.repo) = (page, job, repo) }
}

/// Something that the window helps with in a sheet.
public enum Errand: Codable, Hashable, Identifiable, Sendable {
    /// The way from an empty runner to its first job.
    case setUp
    case renewToken(Int64)
    /// To watch another Mac, with the file of its invitation.
    case join(URL)
    /// To send messages to an iPhone, with the file that came from it.
    case addPhone(URL?)
    public var id: Self { self }
}

/// What the window shall show, and of which Mac. No Mac means the one it
/// already shows.
public struct Destination: Codable, Hashable, Sendable {
    public var place: Place
    public var machine: Machine.ID?
    public var errand: Errand?
    public init(_ place: Place, on machine: Machine.ID? = nil, for errand: Errand? = nil) {
        (self.place, self.machine, self.errand) = (place, machine, errand)
    }
}

/// The state behind the views, for the menu bar process and for the window
/// process.
@Observable
public final class AppModel {
    public let settings: SettingsStore
    public let fleet: Fleet
    public let engine: EngineService
    public let login: LoginItem
    public let version: String
    /// Whether Apple's program that runs the VMs is on this Mac.
    public private(set) var hasContainerTool: Bool
    private let findTool: () -> Bool
    let tool: ToolInstaller
    let updater: AppUpdater

    /// How the last click on something like Pause or Stop went, when that is
    /// worth a word. It goes away on its own.
    private var said: (link: Machine.ID, note: Note)?
    private var silence: Task<Void, Never>?

    public private(set) var place = Place(.overview)
    /// The sheet in front of the window.
    public var errand: Errand?
    private var past: [Place] = []
    private var future: [Place] = []
    private var chosen: Machine.ID?

    /// Shows the window. Each process has its own way.
    @ObservationIgnored public var showWindow: (Destination) -> Void = { _ in }
    /// Ends all processes of the app. The engine goes on.
    @ObservationIgnored public var quit: () -> Void = {}
    @ObservationIgnored var closePanel: () -> Void = {}
    /// Opens another copy of the app, and ends the other processes of this one.
    @ObservationIgnored public var restart: @MainActor @Sendable (URL) async throws -> Void = { _ in }
    /// Ends this process only.
    @ObservationIgnored public var leave: @MainActor @Sendable () -> Void = {}

    public init(settings: SettingsStore, fleet: Fleet, engine: EngineService, login: LoginItem, version: String, findTool: @escaping () -> Bool = { ContainerTool.isInstalled }, tool: ToolInstaller = ToolInstaller(), updater: AppUpdater = AppUpdater(app: nil)) {
        (self.settings, self.fleet, self.engine, self.login, self.version) = (settings, fleet, engine, login, version)
        (hasContainerTool, self.findTool, self.tool, self.updater) = (findTool(), findTool, tool, updater)
        Paint.shared.mode = settings.value.colors
    }

    /// Looks at everything again that the user can change outside of the app,
    /// such as in Terminal or with an installer.
    public func lookAgain() async {
        hasContainerTool = findTool()
        fleet.retryNow()
        login.refresh()
        if let folder = settings.value.oldTokens, !EngineService.OlderInstall.hasTokenFiles(in: folder) { settings.value.oldTokens = nil }
        await engine.refresh()
    }

    func installTool() { tool.install { self.hasContainerTool = true } }

    /// Whether something about Apple's tool is left to do, or goes on.
    var showsTool: Bool { !hasContainerTool || tool.step != nil || tool.problem != nil }

    /// Whether work goes on that would stop halfway with this process. macOS
    /// itself stops the runner, so nobody has to wait for that.
    public var isBusy: Bool { ![nil, .stopping].contains(engine.work) || tool.step != nil || ![nil, .look].contains(updater.step) }

    // MARK: New versions of the app

    /// The number of a release that is newer than this app.
    var newVersion: String? { settings.value.newestVersion.flatMap { AppVersion.isOlder(version, than: $0) ? $0 : nil } }

    /// The other Macs whose app is older than this one, or than the newest
    /// release. Only their own app can update them.
    var olderMacs: [(link: MachineLink, version: String)] {
        let newest = newVersion ?? version
        return fleet.links.compactMap { link in
            guard link.machine.route != .thisMac, let its = link.snapshot?.version, AppVersion.isOlder(its, than: newest) else { return nil }
            return (link, its)
        }
    }

    func lookForUpdate() async { if let newest = await updater.look() { settings.value.newestVersion = newest } }

    /// Once a day, while the user wants it. Without a network it says nothing.
    public func keepLookingForUpdates() async {
        guard updater.app != nil else { return }
        while !Task.isCancelled {
            if settings.value.looksForUpdates {
                await lookForUpdate()
                updater.problem = nil
            }
            try? await Task.sleep(for: .seconds(86_400), tolerance: .seconds(3600))
        }
    }

    func update() { updater.install(over: version, restart: restart, leave: leave) }

    /// Returns when this process can end.
    public func finishWork() async { for await isBusy in Observations({ self.isBusy }) where !isBusy { return } }

    /// The Mac whose pages the window shows.
    public var link: MachineLink? { fleet[chosen] ?? fleet.links.first }

    /// Only the Mac that runs the jobs can change their settings.
    var canChangeRunner: Bool { link?.machine.route == .thisMac }

    func choose(_ link: MachineLink) {
        chosen = link.id
        if place.job != nil || (!canChangeRunner && place.page != .alerts && Page.runner.contains(place.page)) { go(Place(.overview)) }
        if place.repo != nil { go(Place(.jobs)) }
    }

    /// Starts the engine on this Mac and watches it. The wizard goes on from
    /// there.
    func runJobsHere() async { await change(then: .setUp) { await $0.turnOn() } }

    /// Starts the engine that was turned off, with all that it knows.
    func startAgain() async { await change { await $0.turnOn() } }

    /// Takes over from the older version, with all that it knows.
    func moveOver(from older: EngineService.OlderInstall) async {
        await change { await $0.moveOver(from: older) }
        remindOfTokens(of: older)
    }

    /// The older version kept its tokens in plain files, and those stay when
    /// the app takes its place.
    private func remindOfTokens(of older: EngineService.OlderInstall) {
        if engine.state == .on, engine.problem == nil, older.hasTokenFiles { settings.value.oldTokens = older.data }
    }

    func deleteOldTokens(in folder: URL) async throws {
        try await engine.forgetTokens(in: folder)
        settings.value.oldTokens = nil
    }

    /// Starts the engine on this Mac with nothing in it.
    func startFresh() async {
        var older: EngineService.OlderInstall?
        if case .older(let install) = engine.state { older = install }
        await change(then: .setUp) { await $0.startFresh() }
        guard engine.problem == nil else { return }
        if let older { remindOfTokens(of: older) }
        // The numbers of the repositories start again, so the widgets would
        // show the wrong ones.
        let mine = settings.value.machines.first { $0.route == .thisMac }?.id
        settings.value.widgets.removeAll { $0.id.machine == mine }
    }

    /// The window goes to the Overview, unless the user went somewhere else in
    /// the meantime: running jobs may take long to finish.
    private func change(then errand: Errand? = nil, _ work: (EngineService) async -> Void) async {
        let start = place
        await work(engine)
        guard engine.state == .on, engine.problem == nil else { return }
        showThisMac()
        guard place == start, let mine = settings.value.machines.first(where: { $0.route == .thisMac }) else { return }
        go(to: Destination(Place(.overview), on: mine.id, for: errand))
    }

    /// Whether a runner is here that the app does not show, because the user
    /// removed this Mac from the list.
    var hidesThisMac: Bool {
        [.on, .off].contains(engine.state) && !settings.value.machines.contains { $0.route == .thisMac }
    }

    func showThisMac() {
        if hidesThisMac { settings.value.machines.insert(Machine(route: .thisMac), at: 0) }
    }

    // MARK: Pausing

    /// The runner on this Mac while it answers. Only it can be paused here.
    var myRunner: MachineLink? { fleet.links.first { $0.machine.route == .thisMac && $0.isOnline && $0.snapshot != nil } }

    /// Without an end, new jobs wait until the user resumes.
    func pause(_ link: MachineLink, until end: Date?, everything: Bool) { tell(link, .pause(until: end, everything: everything)) }
    func resume(_ link: MachineLink) { tell(link, .resume) }

    private func tell(_ link: MachineLink, _ call: EngineCall<Done>) {
        Task {
            switch await link.result(of: call) {
            case .success: say(nil, about: link)
            case .failure(let error): say(Note(error), about: link)
            }
        }
    }

    // MARK: Telling

    func note(about link: MachineLink) -> Note? { said?.link == link.id ? said?.note : nil }

    func say(_ note: Note?, about link: MachineLink) {
        silence?.cancel()
        said = note.map { (link.id, $0) }
        if note != nil { silence = later(.seconds(12)) { self.said = nil } }
    }

    // MARK: Other Macs

    /// Shows the Mac that this one was invited to.
    func watch(_ machine: Machine) {
        if let old = settings.value.watch(machine) { WatchKey(for: old).forget() }
        go(to: Destination(Place(.overview), on: machine.id))
    }

    func stopWatching(_ machine: Machine) {
        settings.value.machines.removeAll { $0.id == machine.id }
        if machine.route.isInvited { WatchKey(for: machine.id).forget() }
    }

    /// Opens a file that came over: from an iPhone, or the invitation of
    /// another Mac.
    public func openFile(_ file: URL) {
        guard PhonePass(file: file) != nil else { return open(Place(.machines), for: .join(file)) }
        let mine = fleet.links.first { $0.machine.route == .thisMac }
        open(Place(mine == nil ? .overview : .alerts), on: mine, for: .addPhone(file))
    }

    // MARK: Going around

    public func open(_ place: Place, on link: MachineLink? = nil, for errand: Errand? = nil) {
        closePanel()
        showWindow(Destination(place, on: link?.id, for: errand))
    }

    /// Moves the window to another place.
    public func go(to destination: Destination) {
        if let machine = destination.machine { chosen = machine }
        go(destination.place)
        switch destination.errand {
        case .setUp, .renewToken: if canChangeRunner { errand = destination.errand }
        case .join, .addPhone: errand = destination.errand
        case nil: break
        }
    }

    func go(_ next: Place) {
        guard next != place else { return }
        past.append(place)
        future = []
        place = next
    }

    var canGoBack: Bool { !past.isEmpty }
    var canGoForward: Bool { !future.isEmpty }

    func back() {
        guard let last = past.popLast() else { return }
        future.append(place)
        place = last
    }

    func forward() {
        guard let next = future.popLast() else { return }
        past.append(place)
        place = next
    }
}

extension Page {
    static let watching: [Page] = [.overview, .jobs, .activity]
    static let runner: [Page] = [.repos, .images, .limits, .pause, .alerts]
    static let app: [Page] = [.general, .menuBar, .widgets, .machines, .about]

    var title: String {
        switch self {
        case .overview: "Overview"
        case .jobs: "Jobs"
        case .activity: "Activity"
        case .repos: "Repositories"
        case .images: "Runner Images"
        case .limits: "Limits"
        case .pause: "Pause"
        case .alerts: "Alerts"
        case .general: "General"
        case .menuBar: "Menu Bar & Panel"
        case .widgets: "Widgets"
        case .machines: "Macs"
        case .about: "About"
        }
    }

    var icon: Icon {
        switch self {
        case .overview: .overview
        case .jobs: .job
        case .activity: .clock
        case .repos: .repo
        case .images: .images
        case .limits: .limits
        case .pause: .pause
        case .alerts: .bell
        case .general: .gear
        case .menuBar: .panel
        case .widgets: .widgets
        case .machines: .mac
        case .about: .info
        }
    }
}

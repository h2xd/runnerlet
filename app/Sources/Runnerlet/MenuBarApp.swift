import AppKit
import Observation
import RunnerKit
import RunnerUI

/// The process that starts at login and lives in the menu bar.
final class MenuBarApp: NSObject, NSApplicationDelegate {
    private let model: AppModel
    private let defaults: UserDefaults
    private var item: StatusItem?
    private var tasks: [Task<Void, Never>] = []
    /// The window is on its way already.
    private var wasGivenFile = false

    init(model: AppModel, defaults: UserDefaults) {
        (self.model, self.defaults) = (model, defaults)
        super.init()
        model.showWindow = WindowProcess.open
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = StatusItem(model: model)
        tasks = [Task { await setUp() }, Task { await updateEngine() }, Task { await model.keepLookingForUpdates() }]
        if CommandLine.arguments.contains(WindowProcess.updated) { model.open(Place(.about)) }
    }

    /// The user opened the app again, for example with Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        model.open(Place(.overview))
        return false
    }

    /// From another Mac or an iPhone. When a file starts the app, this comes first.
    func application(_ application: NSApplication, open files: [URL]) {
        guard let file = files.first else { return }
        wasGivenFile = true
        model.openFile(file)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { WindowProcess.leave(model) }

    private func setUp() async {
        await model.engine.refresh()
        if model.settings.value.machines.isEmpty {
            if [.on, .off].contains(model.engine.state) {
                model.settings.value.machines = [Machine(route: .thisMac)]
            } else if !wasGivenFile {
                model.open(Place(.overview))
            }
        }
        let opened = "openedBefore"
        if !defaults.bool(forKey: opened) {
            model.login.set(true)
            defaults.set(model.login.problem == nil, forKey: opened)
        }
    }

    /// After an update of the app, the old engine still runs. The new one
    /// takes over once no job and no build runs.
    private func updateEngine() async {
        let (engine, fleet, version) = (model.engine, model.fleet, model.version)
        let isStale = Observations {
            guard engine.state == .on, engine.work == nil, let link = fleet.links.first(where: { $0.machine.route == .thisMac }) else { return false }
            // It speaks another language, so nobody can ask it about its jobs.
            // It finishes them before it stops.
            if case .otherVersion = link.failure { return true }
            guard link.isOnline, let now = link.snapshot else { return false }
            return now.version != version && now.running.isEmpty && !now.building
        }
        for await stale in isStale where stale {
            await engine.restart()
            return
        }
    }
}

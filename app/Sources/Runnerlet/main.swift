import AppKit
import Observation
import RunnerKit
import RunnerUI
import RunnerWire

/// For development: `-engineSocket <path>` uses another engine and its own
/// settings, and leaves launchd and the login items of this Mac alone.
let devSocket = UserDefaults.standard.string(forKey: "engineSocket")
let defaults = devSocket == nil ? .standard : UserDefaults(suiteName: "local.gh-runner.dev")!

let app = NSApplication.shared
if devSocket == nil, AppPlace.isPassing(Bundle.main.bundleURL) {
    let passing = PassingApp()
    app.delegate = passing
    app.setActivationPolicy(.accessory)
    app.run()
    exit(0)
}
if devSocket == nil { AppPlace.clearMark(of: Bundle.main.bundleURL.appending(path: "Contents/Helpers/gh-runner")) }
let model = AppModel(
    settings: SettingsStore(defaults: defaults),
    fleet: Fleet { MachineLink($0, enginePath: devSocket ?? EnginePaths.installed.socket) },
    engine: devSocket == nil ? EngineService(program: Bundle.main.bundleURL.appending(path: "Contents/Helpers/gh-runner")) : EngineService(showing: .on),
    login: devSocket == nil ? LoginItem() : LoginItem(showing: .on),
    version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
    updater: AppUpdater(app: devSocket == nil ? Bundle.main.bundleURL : nil))
model.quit = WindowProcess.quitAll
model.restart = Moving.restart
model.leave = { NSApp.terminate(nil) }
// The first place to show needs to know the Macs already.
model.fleet.follow(model.settings.value.machines)

let following = [
    Task { for await machines in Observations({ model.settings.value.machines }) { model.fleet.follow(machines) } },
    Task { for await colors in Observations({ model.settings.value.colors }) { Paint.shared.mode = colors } },
]
let waking = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
    MainActor.assumeIsolated { model.fleet.retryNow() }
}

let first = WindowProcess.firstDestination
let delegate: any NSApplicationDelegate = if let first { WindowApp(model: model, showing: first) } else { MenuBarApp(model: model, defaults: defaults) }
app.delegate = delegate
app.setActivationPolicy(first == nil ? .accessory : .regular)
app.run()

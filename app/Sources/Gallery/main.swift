import AppKit
import Metal
import QuartzCore
import RunnerWire
@testable import RunnerKit
@testable import RunnerUI
import SwiftUI

// Writes pictures of the views, light and dark, with the data of a dev
// engine: Gallery <engine socket> <output folder> [names…]
//
// With the name "readme" it makes the pictures of the README, all or those
// that are named too, see scripts/pictures.sh. The options of AppKit can follow, such
// as -AppleLocale en_US.

let arguments = CommandLine.arguments
guard arguments.count >= 3 else { fatalError("usage: Gallery <engine socket> <output folder> [names…]") }
let socket = arguments[1]
let folder = URL(filePath: arguments[2], directoryHint: .isDirectory)
let wanted = Set(arguments.dropFirst(3).prefix { !$0.hasPrefix("-") })
/// With `-colors redGreen`, everything is drawn in that color mode.
let colors = UserDefaults.standard.string(forKey: "colors").flatMap(ColorMode.init)

/// Its own settings, so that several can run at the same time. A path keeps
/// them out of the preferences of the user.
let suite = FileManager.default.temporaryDirectory.appending(path: "gh-runner-gallery-\(getpid())").path

/// The windows look active, although nobody can click them here. Vibrant text
/// is plain: only the window server mixes it with what is behind it.
extension NSObject {
    @objc func galleryYes() -> Bool { true }
    @objc func galleryNo() -> Bool { false }
}
func answer(_ replacement: Selector, _ owner: AnyClass, _ names: [String]) {
    for name in names {
        guard let old = class_getInstanceMethod(owner, Selector((name))), let new = class_getInstanceMethod(NSObject.self, replacement) else { continue }
        method_setImplementation(old, method_getImplementation(new))
    }
}
answer(#selector(NSObject.galleryYes), NSApplication.self, ["isActive", "_isActiveApp"])
answer(#selector(NSObject.galleryYes), NSWindow.self, [
    "isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance", "_hasKeyAppearance", "_hasMainAppearance",
    "_hasActiveAppearanceIgnoringKeyFocus", "_hasActiveControls",
])
answer(#selector(NSObject.galleryYes), NSView.self, ["_usesNonVibrantAppearance"])
answer(#selector(NSObject.galleryNo), NSView.self, ["allowsVibrancy"])

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.applicationIconImage = NSImage(contentsOfFile: "app/Resources/AppIcon.icns")
app.finishLaunching()
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// The same on the page for every picture, as GitHub makes them all equally wide.
/// The panels are three in a row.
nonisolated func corner(_ width: CGFloat) -> CGFloat { width < 400 ? 22 : width * 0.028 }

Task {
    do {
        if wanted == ["icon"] {
            try saveIcon()
            exit(0)
        }
        if wanted == ["share"] {
            try saveShare()
            exit(0)
        }
        if let step = arguments.dropFirst(3).first, ["update-key", "sign"].contains(step) {
            try step == "sign" ? sign(URL(filePath: arguments[4])) : makeUpdateKey()
            exit(0)
        }
        if wanted == ["disk-window"] {
            try DiskWindow.write(to: folder)
            exit(0)
        }
        if wanted == ["disk-image"] {
            try saveDiskImage()
            exit(0)
        }
        if let step = arguments.dropFirst(3).first, step.hasPrefix("film-") {
            try await filmStep(step, Array(arguments.dropFirst(4).prefix { !$0.hasPrefix("-") }))
            exit(0)
        }
        if wanted == ["memory"] {
            try await measure()
            exit(0)
        }
        if wanted.contains("scroll") {
            for page in Page.allCases where wanted.contains("\(page)") || wanted == ["scroll"] && page == .overview { try await checkScrolling(page, seed: UInt64(UserDefaults.standard.integer(forKey: "seed"))) }
            exit(0)
        }
        if wanted == ["coffee-cost"] {
            try await measureCoffee()
            exit(0)
        }
        if wanted.contains("readme") {
            try await readmePictures()
            exit(0)
        }
        if wanted.contains(where: { $0.hasPrefix("setup") }) {
            try await setupPictures()
            exit(0)
        }
        if wanted.contains(where: { $0.hasPrefix("pause") }) {
            try await pausePictures()
            exit(0)
        }
        if wanted.contains(where: { $0.hasPrefix("rule") }) {
            try await rulePictures()
            exit(0)
        }
        try menuBarPictures()
        let mine = Machine(route: .thisMac)
        let panelSize = CGSize(width: PanelView.width + 2 * PanelView.margin, height: 700)
        let single = model([mine])
        let several = model([mine, Machine(route: .ssh("lab"), nickname: "Lab"), Machine(route: .ssh("studio"), nickname: "Studio")])
        let old = EngineService.OlderInstall(program: URL(filePath: "/old/gh-runner"), data: URL(filePath: "/old/data"))
        try await Task.sleep(for: .seconds(1))
        try await picture("panel", size: panelSize) { PanelView(model: single) }
        try await picture("panels", size: panelSize) { PanelView(model: several) }
        try await picture("empty", size: CGSize(width: panelSize.width, height: 300)) { PanelView(model: model([])) }
        for place in Page.allCases {
            single.go(Place(place))
            try await page("page-\(place)", single)
            try await page("small-\(place)", single, width: 760, height: 520)
            if place == .overview || place == .menuBar { try await page("page-\(place)-tall", single, height: 1040) }
        }
        single.settings.value.oldTokens = old.data
        single.go(Place(.overview))
        try await page("old-tokens", single)
        try await picture("old-tokens-panel", size: panelSize) { PanelView(model: single) }
        single.settings.value.oldTokens = nil
        for varied in [false, true] {
            addWidgets(single, varied: varied)
            if !varied, single.settings.value.widgets.count == 5 { single.settings.value.widgets.removeLast(2) }
            let name = varied ? "varied" : "all"
            try await picture("widgets-\(name)-panel", size: CGSize(width: panelSize.width, height: 980)) { PanelView(model: single) }
            single.go(Place(.widgets))
            try await page("widgets-\(name)", single, height: 860)
        }
        single.go(Place(.menuBar))
        try await page("widgets-menubar", single, height: 860)
        single.go(Place(.jobs, repo: single.link?.snapshot?.repos.first?.id))
        try await page("widgets-jobs", single)
        single.settings.value.widgets = []
        if let job = single.link?.snapshot?.recent.first {
            single.go(Place(.jobs, job: job.id))
            try await page("page-job", single)
        }
        if isWanted("walk") { try await checkClock() }
        try await walk(several)
        try await walk(model([]))
        try await walk(model([], engine: .absent, hasTool: false))
        several.choose(several.fleet.links[0])
        several.go(Place(.machines))
        try await page("page-macs", several)
        several.choose(several.fleet.links[1])
        several.go(Place(.alerts))
        try await page("page-alerts-watching", several)
        several.choose(several.fleet.links[2])
        several.go(Place(.overview))
        try await page("page-offline", several)
        for (name, step) in [("new", nil), ("download", .download(0.43)), ("none", nil)] as [(String, AppUpdater.Step?)] {
            let model = model([mine, Machine(route: .ssh("lab"), nickname: "Lab")], updater: AppUpdater(showing: step))
            model.settings.value.newestVersion = name == "none" ? Release.newest.number : "9.0.0"
            model.go(Place(.about))
            try await page("update-\(name)", model)
            if name == "new" { try await picture("update-panel", size: CGSize(width: panelSize.width, height: 820)) { PanelView(model: model) } }
        }
        lent: do {
            several.choose(several.fleet.links[0])
            addWidgets(several, varied: false)
            guard let lab = several.fleet.links[1].snapshot?.repos.first else { break lent }
            several.settings.value.widgets.add([RepoWidget.ID(machine: several.fleet.links[1].id, repo: lab.id)])
            several.go(Place(.widgets))
            try await page("widgets-macs", several, height: 860)
            several.settings.value.widgets = []
        }
        let blank = model([])
        blank.go(Place(.widgets))
        try await page("widgets-none", blank)
        try await page("welcome", model([]))
        try await page("welcome-absent", model([], engine: .absent, hasTool: false))
        for (name, step) in [("download", .download(0.43)), ("install", .install)] as [(String, ToolInstaller.Step)] {
            try await page("welcome-\(name)", model([], engine: .absent, hasTool: false, tool: ToolInstaller(showing: step)))
        }
        try await page("welcome-older", model([], engine: .older(old)))
        let calm = single.link!
        try await sheet("coffee", width: 720, height: 520) { JobsPageView(link: calm, model: single, result: .running) }
        try await sheet("jobs-stopped", width: 720, height: 520) { JobsPageView(link: calm, model: single, result: .stopped) }
        single.go(Place(.jobs, job: 999_999))
        try await page("page-nojob", single, height: 520)

        // Nothing in the list, and Macs that need help.
        for (name, state) in [("hidden", .on), ("none", .absent)] as [(String, EngineService.State)] {
            let model = model([], engine: state)
            model.go(Place(.machines))
            try await page("macs-\(name)", model, height: 520)
        }
        let lost = model([Machine(route: .ssh("studio"), nickname: "Studio"), Machine(route: .ssh("typo"), nickname: "Lab")])
        lost.go(Place(.machines))
        try await page("macs-lost", lost)

        // Macs that were there a moment ago.
        for (name, state) in [("off", .off), ("silent", .on)] as [(String, EngineService.State)] {
            let model = model([mine], engine: state)
            while model.link?.snapshot == nil { try await Task.sleep(for: .seconds(0.1)) }
            model.link?.stop()
            try await picture("gone-\(name)-panel", size: CGSize(width: panelSize.width, height: 260)) { PanelView(model: model) }
            for place in [Page.overview, .limits] {
                model.go(Place(place))
                try await page("gone-\(name)-\(place)", model)
            }
        }
        try await picture("lost-panel", size: CGSize(width: panelSize.width, height: 320)) { PanelView(model: lost) }
        for (name, state) in [("older", .older(old)), ("absent", .absent), ("off", .off)] as [(String, EngineService.State)] {
            let model = model([mine], engine: state)
            model.go(Place(.general))
            try await page("engine-\(name)", model, height: 520)
        }
        if let link = single.link { try await snippetPictures(link) }
        try await sheet("sheet-mac", width: 600, height: 420) { MacSheet(model: several) }
        try await invitationPictures(single, folder: folder)
        try await phonePictures(single, folder: folder)
        try await sheet("sheet-mac-edit", width: 600, height: 420) { MacSheet(model: several, edited: several.settings.value.machines.last) }
        let invited = model([mine, Machine(route: .invited("ann@studio.local"), nickname: "Studio")])
        try await sheet("sheet-mac-invited", width: 600, height: 420) { MacSheet(model: invited, edited: invited.settings.value.machines.last) }
        UserDefaults().removePersistentDomain(forName: suite)
        exit(0)
    } catch {
        print(error)
        exit(1)
    }
}
app.run()

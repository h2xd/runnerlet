@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

/// The screen of the menu bar scene, in points.
enum FilmScreen {
    static let size = CGSize(width: 1120, height: 670)
    static let panel = CGSize(width: PanelView.width + 2 * PanelView.margin, height: size.height - MenuBar.height)
    /// Windows as high as what is in them, so nothing is cut at their edge.
    static let limits = CGSize(width: 780, height: 760), widgets = CGSize(width: 780, height: 720), overview = CGSize(width: 940, height: 790)
    /// The RAM for each job, from what the steppers show to the limit in the hint.
    static let memory = Array(stride(from: 4096, through: 2560, by: -64))
}

/// The pictures of the app that the film shows: windows without anything around
/// them, and panels on their part of the screen. In three groups, for three
/// engines at the same time.
func filmParts(_ group: String) async throws {
    let mine = Machine(route: .thisMac, nickname: "Mac mini")
    let single = model([mine])
    try await Task.sleep(for: .seconds(1))
    guard let link = single.link, let now = link.snapshot else { throw CocoaError(.fileReadNoSuchFile) }
    while link.snapshot?.cpu.jobs ?? 0 < 0.05 { try await Task.sleep(for: .seconds(0.1)) }
    if group != "windows" {
        let memory = FilmScreen.memory.enumerated().filter { ($0.offset % 2 == 0) == (group == "exact-1") }.map(\.element)
        // The page opens Advanced by itself when the steppers cannot show the number.
        var switchedOn: NSImage?
        for memory in memory.filter({ $0 % 512 != 0 }) + memory.filter({ $0 % 512 == 0 }) {
            switchedOn = try await limits("exact-\(memory)", single, link, jobs: 3, memory: memory, like: switchedOn, isAdvanced: true)
        }
        return
    }

    for jobs in [2, 3] { try await limits("limits-\(jobs)", single, link, jobs: jobs, memory: 4096) }

    let several = model([mine, Machine(route: .invited("ann@mac-studio.local"), nickname: "Mac Studio")])
    try await window("overview", several, Place(.overview), FilmScreen.overview)

    let rows: [PanelStyle.Section] = [.usage, .repos, .recent]
    single.settings.value.panel.rows = PanelStyle.Section.allCases.map { PanelStyle.Row(section: $0, shown: rows.contains($0)) }
        .sorted { (rows.firstIndex(of: $0.section) ?? rows.count) < (rows.firstIndex(of: $1.section) ?? rows.count) }
    single.settings.value.panel.recentCount = 2
    single.settings.value.hiddenHint = now.limitsHint?.topic
    single.settings.value.menuBar.colored = true
    try await panel("panel-empty", nil)
    func widget(_ repo: Int, _ size: RepoWidget.Size, _ figure: RepoWidget.Figure, _ chart: RepoWidget.Chart) -> RepoWidget {
        var widget = RepoWidget(.init(machine: link.id, repo: now.repos[repo].id))
        (widget.size, widget.figure, widget.chart) = (size, figure, chart)
        return widget
    }
    let (shop, api, app) = (widget(0, .small, .passed, .jobs), widget(1, .small, .time, .days), widget(2, .wide, .passed, .jobs))
    for (number, widgets) in [[shop, api, app], [app, shop, api]].enumerated() {
        single.settings.value.widgets = widgets
        try await panel("panel-\(number + 1)", single)
        try await window("widgets-\(number + 1)", single, Place(.widgets), FilmScreen.widgets)
    }
}

/// The Limits page, with steppers or with exact fields. A switch that is
/// clicked without a screen never moves, so it is taken from a picture like it.
@discardableResult
private func limits(
    _ name: String, _ model: AppModel, _ link: MachineLink, jobs: Int, memory: Int, like other: NSImage? = nil, isAdvanced: Bool = false
) async throws -> NSImage {
    var run = try await link.ask(.runSettings)
    (run.maxVms, run.memoryMB) = (jobs, memory)
    _ = try await link.ask(.save(run))
    var clicked: CGRect?
    let page = try await windowPicture(name, model, Place(.limits), FilmScreen.limits) { window in
        guard isAdvanced, let toggle = window.contentView?.firstSwitch, toggle.state == .off else { return }
        toggle.performClick(nil)
        clicked = toggle.convert(toggle.bounds, to: nil).insetBy(dx: -4, dy: -4)
    }
    guard let clicked else {
        try savePart(page, name)
        return page
    }
    guard let other else { throw CocoaError(.fileReadNoSuchFile) }
    let whole = NSImage(size: page.size, flipped: false) { all in
        page.draw(in: all)
        other.draw(in: clicked, from: clicked, operation: .copy, fraction: 1)
        return true
    }
    try saveSharp(whole, "parts/\(name)")
    return other
}

private func window(_ name: String, _ model: AppModel, _ place: Place, _ size: CGSize) async throws {
    try savePart(try await windowPicture(name, model, place, size), name)
}

private func windowPicture(
    _ name: String, _ model: AppModel, _ place: Place, _ size: CGSize, ready: (NSWindow) -> Void = { _ in }
) async throws -> NSImage {
    model.go(place)
    return try await draw(name, .aqua, size, { pageWindow(model, size) }, ready: { window in
        settle(window)
        ready(window)
    })
}

/// The place of the panel on the screen, with the panel or without.
private func panel(_ name: String, _ model: AppModel?) async throws {
    let size = FilmScreen.panel
    let view = ZStack(alignment: .top) {
        Backdrop(isPale: true).frame(height: FilmScreen.size.height).offset(y: -MenuBar.height)
        if let model { PanelView(model: model) }
    }
    try savePart(try await draw(name, .aqua, size) {
        viewWindow(size, view.frame(width: size.width, height: size.height, alignment: .top).clipped())
    }, name)
}

private func savePart(_ image: NSImage, _ name: String) throws {
    if let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) { try save(picture, "parts/\(name)") }
}

private extension NSView {
    var firstSwitch: NSSwitch? { self as? NSSwitch ?? subviews.lazy.compactMap(\.firstSwitch).first }
}


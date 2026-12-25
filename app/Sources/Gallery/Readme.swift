import AppKit
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

// The pictures of the README.

func readmePictures() async throws {
    let mine = Machine(route: .thisMac, nickname: "Mac mini")
    let (single, several) = (model([mine]), model([mine, Machine(route: .invited("ann@mac-studio.local"), nickname: "Mac Studio")]))
    if isInReadme("header") {
        let renderer = ImageRenderer(content: Header())
        renderer.scale = sharpness(Header.size.width)
        if let image = renderer.cgImage { try save(image, "header") }
    }
    try await readme("how", width: HowItWorks.size.width, height: HowItWorks.size.height) { HowItWorks() }
    try await readme("pick", width: PickImage.size.width, height: PickImage.size.height) { PickImage() }
    try await readme("push", width: PushMessages.size.width, height: PushMessages.size.height) { PushMessages() }
    try await readme("colors", width: ColorModes.size.width, height: ColorModes.size.height) { ColorModes() }
    try await Task.sleep(for: .seconds(1))
    guard let link = single.link, let now = link.snapshot else { return }
    guard !now.repos.isEmpty else {
        return try await readme("guide", width: MainView.size.width, height: SetupWizard.size.height + 2 * plateEdge) {
            SetupWizard(link: link, model: single)
                .background {
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: Color(0x00226E, 0.45), radius: 24, y: 14)
                }
        }
    }
    guard now.pause == nil else { return try await readme("pause", single, at: Place(.pause)) }
    guard !now.running.isEmpty else {
        single.settings.value.hiddenHint = now.limitsHint?.topic
        return try await readme("todo", panel: single, lastJobs: 2, without: .history)
    }
    // The first reading of an engine comes without the jobs, soon after the
    // stored one that has them.
    var steps = 0
    while steps < 30 {
        steps = link.snapshot?.cpu.jobs ?? 0 < 0.05 ? 0 : steps + 1
        try await Task.sleep(for: .seconds(0.1))
    }
    if wanted.contains("release") { try await saveRelease(single) }
    try await readme("panel", panel: single, lastJobs: 2)
    try await readme("repos", single, at: Place(.repos))
    try await readme("images", single, at: Place(.images))
    if let job = now.running.first?.jobId { try await readme("job", single, at: Place(.jobs, job: job)) }
    try await readme("macs", several, at: Place(.machines))
    try await readme("limits", single, at: Place(.limits))

    let reading = MenuBarLayout.Source(name: "Mac mini", reading: .init(busy: 2, slots: 3, cpu: now.cpu, memory: now.memory))
    var (percent, colored) = (MenuBarStyle(), MenuBarStyle())
    (percent.jobs, percent.cpu, percent.memory) = (.number, .percent, .percent)
    colored.colored = true
    let marks: [MenuBarLayout.Mark] = [.init(name: "storefront", result: .running), .init(name: "api", result: .success), .init(name: "docs", result: .failure)]
    try await readmeDesktop(single, MenuBarLayout([reading], style: colored))
    try await readme("menubar", width: 640, height: 84) {
        HStack(spacing: 16) {
            MenuBarPiece(layout: MenuBarLayout([reading], style: MenuBarStyle()))
            MenuBarPiece(layout: MenuBarLayout([reading], style: percent))
            MenuBarPiece(layout: MenuBarLayout([reading], style: colored), colored: true)
            MenuBarPiece(layout: MenuBarLayout([reading], marks: marks, style: colored), colored: true)
        }
    }
    single.settings.value.menuBar.colored = true
    try await readme("look", single, at: Place(.menuBar))
    let varied = withWidgets(single, of: now.repos.map(\.id))
    try await readme("widgets", panel: varied, lastJobs: 2, without: .history)
    try await readme("edit", varied, at: Place(.widgets))
}

/// Writes one file for each look, with round corners and a thin edge.
func readme(_ name: String, size: CGSize, corner: CGFloat, _ make: () -> NSWindow) async throws {
    guard isInReadme(name) else { return }
    for (look, suffix) in looks {
        try saveSharp(framed(try await draw(name, look, size, make, ready: settle), look, corner: corner), "\(name)\(suffix)", scale: sharpness(size.width))
    }
}

/// A window in front of the plate.
func readme(_ name: String, _ model: AppModel, at place: Place) async throws {
    guard isInReadme(name) else { return }
    model.go(place)
    let inside = MainView.size, size = CGSize(width: inside.width + 2 * plateEdge, height: inside.height + 2 * plateEdge)
    for (look, suffix) in looks {
        let page = framed(try await draw(name, look, inside, { pageWindow(model, inside) }, ready: settle), look, corner: 26)
        let drawn = try await draw(name, look, size, {
            viewWindow(size, ZStack { Backdrop(); Image(nsImage: page).shadow(color: Color(0x00226E, 0.45), radius: 24, y: 14) })
        })
        try saveSharp(framed(drawn, look, corner: corner(size.width)), "\(name)\(suffix)", scale: sharpness(size.width))
    }
}

func readme(_ name: String, width: CGFloat, height: CGFloat, isPale: Bool = false, @ViewBuilder _ content: () -> some View) async throws {
    let (view, size) = (content(), CGSize(width: width, height: height))
    try await readme(name, size: size, corner: corner(width)) { viewWindow(size, ZStack { Backdrop(isPale: isPale); view }) }
}

/// The whole panel, with the same room above it as below. It shows fewer parts
/// where it would not fit.
func readme(_ name: String, panel model: AppModel, lastJobs: Int, without hidden: PanelStyle.Section? = nil) async throws {
    let before = model.settings.value.panel
    defer { model.settings.value.panel = before }
    model.settings.value.panel.recentCount = lastJobs
    for place in model.settings.value.panel.rows.indices where model.settings.value.panel.rows[place].section == hidden {
        model.settings.value.panel.rows[place].shown = false
    }
    try await readme(name, width: panelPiece.width, height: panelPiece.height, isPale: true) { PanelView(model: model).padding(.top, 10) }
}

/// With the end of the name of the file.
let looks = [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")]

func isInReadme(_ name: String) -> Bool { wanted == ["readme"] || wanted.contains(name) }

/// Then no text field shows a cursor, and no scroll bar stays. They do not fade
/// out while the screen is off.
func settle(_ window: NSWindow) {
    window.makeFirstResponder(window.contentView?.firstList)
    window.contentView?.hideScrollBars()
}

func framed(_ image: NSImage, _ look: NSAppearance.Name, corner: CGFloat) -> NSImage {
    NSImage(size: image.size, flipped: false) { box in
        NSBezierPath(roundedRect: box, xRadius: corner, yRadius: corner).addClip()
        image.draw(in: box)
        let edge = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: corner - 0.5, yRadius: corner - 0.5)
        NSColor(white: 1, alpha: 0.22).setStroke()
        edge.stroke()
        return true
    }
}

func pageWindow(_ model: AppModel, _ size: CGSize) -> NSWindow {
    let window = MainWindow.make(model)
    window.setContentSize(size)
    return window
}

func viewWindow(_ size: CGSize, _ view: some View) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view.environment(\.locale, Format.locale).transaction { $0.disablesAnimations = true })
    return window
}

/// GitHub shows a picture with 840 points at most, so more would only be a larger file.
func sharpness(_ width: CGFloat) -> CGFloat { min(2, 1690 / width) }

let plateEdge: CGFloat = 40

/// The whole screen: the window, and the open panel in front of it.
func readmeDesktop(_ model: AppModel, _ layout: MenuBarLayout) async throws {
    guard isInReadme("desktop") else { return }
    let (size, inside) = (CGSize(width: 1360, height: 800), MainView.size)
    model.go(Place(.overview))
    for (look, suffix) in looks {
        let page = framed(try await draw("desktop", look, inside, { pageWindow(model, inside) }, ready: settle), look, corner: 26)
        let drawn = try await draw("desktop", look, size, {
            viewWindow(size, ZStack(alignment: .topTrailing) {
                Backdrop(isPale: true)
                Image(nsImage: page).shadow(color: Color(0x00226E, 0.45), radius: 28, y: 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, 34).padding(.top, 72)
                MenuBar(layout: layout, menus: MainMenu.make(for: model).items.compactMap { $0.submenu?.title })
                PanelView(model: model).frame(width: PanelView.width + 2 * PanelView.margin)
                    .padding(.top, MenuBar.height).padding(.trailing, MenuBar.itemFromRight - PanelView.width / 2 - PanelView.margin)
            })
        })
        try saveSharp(framed(drawn, look, corner: corner(size.width)), "desktop\(suffix)", scale: sharpness(size.width))
    }
}

let panelPiece = CGSize(width: PanelView.width + 2 * PanelView.margin, height: 696)

/// A piece of the menu bar.
struct MenuBarPiece: View {
    var layout: MenuBarLayout
    var colored = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(nsImage: MenuBarImage(layout: layout, inks: colored ? Paint.shared.inks : nil).image)
            .renderingMode(colored ? .original : .template)
            .foregroundStyle(scheme == .dark ? .white : .black)
            .padding(.horizontal, 12).frame(height: 30)
            .card(15)
    }
}

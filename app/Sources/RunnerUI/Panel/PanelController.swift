import AppKit
import RunnerKit
import SwiftUI

/// Shows the panel below the menu bar item. The views exist only while the
/// panel is open.
final class PanelController {
    var onClose: () -> Void = {}
    private let model: AppModel
    private var window: PanelWindow?
    private var monitors: [Any] = []

    init(model: AppModel) {
        self.model = model
        model.closePanel = { [weak self] in self?.close() }
    }

    var isOpen: Bool { window != nil }

    /// The window is as tall as the screen and clear, with the content at
    /// its top. So the content can grow and shrink without moving a window,
    /// and clicks beside it go to whatever is behind.
    func open(below anchor: NSRect, on screen: NSScreen?) {
        guard let area = (screen ?? .main)?.visibleFrame else { return }
        Task { await model.lookAgain() }
        let size = NSSize(width: PanelView.width + 2 * PanelView.margin, height: anchor.minY - area.minY)
        let x = min(max(anchor.midX - size.width / 2, area.minX), area.maxX - size.width)
        let window = PanelWindow(contentRect: NSRect(origin: NSPoint(x: x, y: area.minY), size: size))
        window.contentView = NSHostingView(rootView: PanelView(model: model).environment(\.locale, Format.locale))
        window.onEscape = { [weak self] in self?.close() }
        window.makeKeyAndOrderFront(nil)
        self.window = window
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.close() },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                if event.window !== self?.window, !(event.window?.isStatusBar ?? false) { self?.close() }
                return event
            },
        ].compactMap { $0 }
    }

    func close() {
        guard let window else { return }
        self.window = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        onClose()
        // Not with an animation of AppKit: while the display is off it never
        // ends, and it keeps the window and a thread for good.
        Task {
            for step in (0..<8).reversed() {
                window.alphaValue = Double(step) / 8
                try? await Task.sleep(for: .milliseconds(15))
            }
            window.orderOut(nil)
            window.contentView = nil
        }
    }
}

private extension NSWindow {
    /// The click on the item closes the panel by itself.
    var isStatusBar: Bool { level == .statusBar && !(self is PanelWindow) }
}

final class PanelWindow: NSPanel {
    var onEscape: () -> Void = {}

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none // see `close`
        title = "Runnerlet"
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

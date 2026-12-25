import AppKit
import RunnerKit
import SwiftUI

/// The window. Closing it ends its process, see `WindowProcess`.
public final class MainWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: AppModel
    /// Ends the process after work that goes on behind a closed window.
    private var leaving: Task<Void, Never>?

    public init(model: AppModel) {
        (window, self.model) = (Self.make(model), model)
        super.init()
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("main")
    }

    public func show() {
        leaving?.cancel()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    static func make(_ model: AppModel) -> NSWindow {
        let smallest = MainView.smallest
        let view = MainView(model: model).frame(minWidth: smallest.width, minHeight: smallest.height)
        let host = NSHostingController(rootView: view.environment(\.locale, Format.locale))
        host.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.title = model.place.page.title
        window.setContentSize(MainView.size)
        window.isReleasedWhenClosed = false
        return window
    }

    public func hide() { window.orderOut(nil) }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.isBusy else { return true }
        hide()
        leaving = Task { [model] in
            await model.finishWork()
            if !Task.isCancelled { NSApp.terminate(nil) }
        }
        return false
    }

    public func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}

import AppKit
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI
import Synchronization

/// Scrolls through a page in windows of many sizes. A layout that never
/// settles holds the app forever, and only at some sizes and places, so
/// another thread ends the program then and says where.
func checkScrolling(_ page: Page, seed: UInt64) async throws {
    var dice = SeededDice(state: seed)
    let model = model([Machine(route: .thisMac)])
    model.go(Place(page))
    let window = SeenWindow(contentViewController: MainWindow.make(model).contentViewController!)
    window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
    window.setContentSize(MainView.size)
    window.orderBack(nil)
    try await Task.sleep(for: .seconds(2))
    guard let content = window.contentView else { return }
    let watch = StuckWatch()
    var places = 0
    let end = ContinuousClock.now + .seconds(40)
    var height = MainView.smallest.height
    while .now < end {
        height = height >= 1200 ? MainView.smallest.height + .random(in: 0..<17, using: &dice) : height + 17
        let width = [MainView.smallest.width, MainView.size.width, 1100, 1400].randomElement(using: &dice) ?? MainView.size.width
        let size = CGSize(width: width, height: height)
        window.setContentSize(size)
        try await Task.sleep(for: .milliseconds(20))
        guard let scroll = scrollViews(in: content).max(by: { $0.frame.width < $1.frame.width }), let paper = scroll.documentView else { continue }
        let bottom = max(0, paper.frame.height - scroll.contentView.bounds.height)
        // All the way in big steps, then the end of the page in small ones.
        let down: [Double] = (0..<12).map { bottom * Double($0) / 12 }
        let foot: [Double] = (0...12).map { bottom - Double(12 - $0) * 7 }
        for y in down + foot {
            watch.isAlive("\(page) at \(Int(size.width)) × \(Int(size.height)), \(Int(y)) down")
            scroll.contentView.scroll(to: CGPoint(x: 0, y: max(0, y)))
            scroll.reflectScrolledClipView(scroll.contentView)
            window.layoutIfNeeded()
            CATransaction.flush()
            try await Task.sleep(for: .milliseconds(5))
            places += 1
        }
    }
    window.orderOut(nil)
    print("\(page): \(places) places, none is stuck")
}

private func scrollViews(in view: NSView) -> [NSScrollView] {
    if let scroll = view as? NSScrollView { return [scroll] }
    return view.subviews.flatMap(scrollViews)
}

private nonisolated final class StuckWatch: Sendable {
    private let last = Mutex((place: "", at: ContinuousClock.now))

    init() {
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: 0.5)
                let (place, at) = last.withLock { $0 }
                if !place.isEmpty, .now - at > .seconds(5) {
                    print("stuck: \(place)")
                    exit(1)
                }
            }
        }
    }

    func isAlive(_ place: String) { last.withLock { $0 = (place, .now) } }
}

/// The same numbers for the same seed, so that a hang can be found again.
private struct SeededDice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

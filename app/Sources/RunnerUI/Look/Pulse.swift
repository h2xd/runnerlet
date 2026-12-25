import AppKit

/// Calls back at a steady pace, and rests while nobody can see the window.
///
/// All of them beat on the same moments, so that many wake the Mac once.
@MainActor
final class Pulse {
    private let pace: TimeInterval
    private let beat: @MainActor () -> Void
    private var timer: Timer?
    private var watch: (any NSObjectProtocol)?
    private weak var window: NSWindow?

    var isOn = true { didSet { if isOn != oldValue { startOrRest() } } }

    init(every pace: TimeInterval, beat: @escaping @MainActor () -> Void) {
        (self.pace, self.beat) = (pace, beat)
    }

    /// Belongs into `viewDidMoveToWindow`. No window ends it.
    func follow(_ window: NSWindow?) {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        self.window = window
        watch = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.startOrRest() }
            }
        }
        startOrRest()
    }

    private func startOrRest() {
        guard isOn, window?.occlusionState.contains(.visible) ?? false else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        beat()
        let first = Date(timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate / pace).rounded(.up) * pace)
        let next = Timer(fire: first, interval: pace, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        next.tolerance = pace / 10
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}

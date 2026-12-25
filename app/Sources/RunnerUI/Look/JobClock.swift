import AppKit
import RunnerKit
import SwiftUI

/// How long a job runs by now, counted up every second.
///
/// A `Text` with the timer style lays out its whole page again each second,
/// which was most of the work of an open window. This one draws only itself.
struct JobClock: View {
    var start: Date
    /// Stands in front of the time.
    var words = ""
    var size: CGFloat = 13
    var weight = NSFont.Weight.regular
    var design = NSFontDescriptor.SystemDesign.default
    var color = NSColor.labelColor

    var body: some View {
        JobClockLabel(clock: self).accessibilityElement().accessibilityLabel("Running since \(Format.time(start))")
    }

    fileprivate var font: NSFont {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        guard design != .default, let other = font.fontDescriptor.withDesign(design) else { return font }
        return NSFont(descriptor: other, size: size) ?? font
    }
}

private struct JobClockLabel: NSViewRepresentable {
    var clock: JobClock

    func makeNSView(context: Context) -> JobClockView { JobClockView() }
    func updateNSView(_ view: JobClockView, context: Context) { view.show(clock) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: JobClockView, context: Context) -> CGSize? {
        let size = nsView.intrinsicContentSize
        return CGSize(width: min(size.width, proposal.width ?? size.width), height: size.height)
    }
}

private final class JobClockView: NSView {
    private var clock = JobClock(start: .now)
    private var style: [NSAttributedString.Key: Any] = [:]
    private var text = ""
    private var size = CGSize.zero
    private lazy var pulse = Pulse(every: 1) { [weak self] in self?.count() }

    func show(_ clock: JobClock) {
        self.clock = clock
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        style = [.font: clock.font, .foregroundColor: clock.color, .paragraphStyle: line]
        text = ""
        count()
    }

    private func count() {
        // To the nearest second: a beat comes a little after its moment.
        let now = Date.now.timeIntervalSinceReferenceDate.rounded()
        let next = clock.words + Format.clock(now - clock.start.timeIntervalSinceReferenceDate.rounded())
        guard next != text else { return }
        // All digits are equally wide, so the room changes only with a new one.
        let hasNewLength = next.count != text.count
        text = next
        needsDisplay = true
        guard hasNewLength else { return }
        let room = (text as NSString).size(withAttributes: style)
        size = CGSize(width: (room.width * 2).rounded(.up) / 2, height: room.height.rounded(.up))
        invalidateIntrinsicContentSize()
    }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { size }
    override func draw(_ dirtyRect: NSRect) { (text as NSString).draw(in: bounds, withAttributes: style) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pulse.follow(window)
    }
}

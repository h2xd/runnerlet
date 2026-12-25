import AppKit
import SwiftUI

/// The sign of a running job. The window server turns it: a spinning SF
/// Symbol is drawn again by the app for every frame, which kept an open
/// window at a third of a CPU core.
struct TurningRing: NSViewRepresentable {
    var color: NSColor
    @Environment(\.accessibilityReduceMotion) private var still

    func makeNSView(context: Context) -> TurningRingView { TurningRingView() }
    func updateNSView(_ view: TurningRingView, context: Context) { (view.color, view.turns) = (color, !still) }
}

final class TurningRingView: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()

    var color = NSColor.systemBlue { didSet { if color != oldValue { needsDisplay = true } } }
    var turns = false { didSet { if turns != oldValue { spin() } } }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for ring in [track, arc] {
            ring.fillColor = nil
            ring.lineCap = .round
            layer?.addSublayer(ring)
        }
        arc.strokeEnd = 0.3
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        arc.strokeColor = color.cgColor
        track.strokeColor = color.withAlphaComponent(0.25).cgColor
    }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        let line = max(1.5, side * 0.12)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in [track, arc] {
            ring.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
            ring.lineWidth = line
            ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: line / 2, dy: line / 2), transform: nil)
        }
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        spin()
    }

    private func spin() {
        arc.removeAnimation(forKey: "turn")
        guard turns, window != nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 1.4
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        arc.add(turn, forKey: "turn")
    }
}

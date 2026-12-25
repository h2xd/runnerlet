import AppKit
import SwiftUI

/// A cup of coffee for the time when no job runs, drawn with letters.
///
/// Every picture of the steam is drawn once. After that a slow timer only
/// swaps which one shows, and it rests while nobody can see the cup.
struct Coffee: NSViewRepresentable {
    /// The size of the letters.
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var still

    func makeNSView(context: Context) -> CoffeeView { CoffeeView(size: size) }
    func updateNSView(_ view: CoffeeView, context: Context) { view.isStill = still }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CoffeeView, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}

enum CoffeeArt {
    static let cup = """
    .________.
    |        |]
    \\        /
     `------'
    """
    static let steamRows = 3

    /// The steam rises along a wave, one row with each picture.
    static let steam: [[String]] = {
        let wave = ["  (  (  (", "   (  (  (", "   )  )  )", "  )  )  )"]
        return wave.indices.map { step in (0..<steamRows).map { row in wave[(row + step) % wave.count] } }
    }()
}

final class CoffeeView: NSView {
    static let pace: TimeInterval = 0.6
    private let font: NSFont
    private let letter: CGSize
    private let cup = CATextLayer()
    let steam = CoffeeArt.steam.map { _ in CATextLayer() }
    private var step = 0
    private lazy var pulse = Pulse(every: Self.pace) { [weak self] in self?.rise() }

    var isStill = false { didSet { pulse.isOn = !isStill } }

    init(size: CGFloat) {
        font = .monospacedSystemFont(ofSize: size, weight: .medium)
        letter = CGSize(width: font.maximumAdvancement.width, height: (size * 1.15).rounded())
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
        for (place, picture) in (steam + [cup]).enumerated() {
            picture.isHidden = place != 0 && picture !== cup
            picture.actions = ["hidden": NSNull(), "contents": NSNull(), "position": NSNull(), "bounds": NSNull()]
            layer?.addSublayer(picture)
        }
    }

    required init?(coder: NSCoder) { fatalError("made in code only") }

    private var cupRows: [Substring] { CoffeeArt.cup.split(separator: "\n") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var intrinsicContentSize: NSSize {
        let columns = cupRows.map(\.count).max() ?? 0
        return NSSize(width: (letter.width * CGFloat(columns)).rounded(.up), height: letter.height * CGFloat(CoffeeArt.steamRows + cupRows.count))
    }

    override func updateLayer() {
        // The layer draws later and would not know light from dark then.
        guard let ink = NSColor(cgColor: NSColor.secondaryLabelColor.cgColor) else { return }
        cup.string = text(cupRows.map { (String($0), ink) })
        for (picture, rows) in zip(steam, CoffeeArt.steam) {
            // It gets thinner on its way up.
            picture.string = text(rows.enumerated().map { row, line in
                (line, ink.withAlphaComponent(ink.alphaComponent * CGFloat(row + 1) / CGFloat(rows.count)))
            })
        }
    }

    private func text(_ rows: [(String, NSColor)]) -> NSAttributedString {
        let lines = NSMutableParagraphStyle()
        (lines.minimumLineHeight, lines.maximumLineHeight) = (letter.height, letter.height)
        let all = NSMutableAttributedString()
        for (row, color) in rows {
            all.append(NSAttributedString(string: row + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: lines]))
        }
        return all
    }

    override func layout() {
        super.layout()
        let steamHeight = letter.height * CGFloat(CoffeeArt.steamRows)
        for picture in steam { picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: steamHeight) }
        cup.frame = CGRect(x: 0, y: steamHeight, width: bounds.width, height: letter.height * CGFloat(cupRows.count))
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for picture in steam + [cup] { picture.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    // MARK: Moving

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pulse.follow(window)
    }

    private func rise() {
        steam[step].isHidden = true
        step = (step + 1) % steam.count
        steam[step].isHidden = false
    }
}

import AppKit
import RunnerKit
import RunnerWire
import SwiftUI

/// The colors in use. A view that reads one is drawn again when the user picks
/// another mode.
@Observable
public final class Paint {
    public static let shared = Paint()
    public var mode = ColorMode.standard { didSet { if mode != oldValue { inks = Inks(mode) } } }
    private(set) var inks = Inks(.standard)
}

/// A palette, ready for drawing.
struct Inks: Equatable {
    let running, passed, failed, attention, cpu, memory, sign: NSColor

    init(_ mode: ColorMode) {
        let palette = Palette(mode)
        (running, passed, failed) = (palette.running.ink, palette.passed.ink, palette.failed.ink)
        (attention, cpu, memory, sign) = (palette.attention.ink, palette.cpu.ink, palette.memory.ink, palette.sign.ink)
    }
}

private extension Palette.Tone {
    var ink: NSColor {
        switch self {
        case .blue: .systemBlue
        case .green: .systemGreen
        case .red: .systemRed
        case .mixed(let light, let dark): NSColor(light: light, dark: dark)
        }
    }
}

/// One color for each meaning, the same everywhere.
extension Color {
    static var running: Color { Color(nsColor: Paint.shared.inks.running) }
    static var passed: Color { Color(nsColor: Paint.shared.inks.passed) }
    static var failed: Color { Color(nsColor: Paint.shared.inks.failed) }
    static var attention: Color { Color(nsColor: Paint.shared.inks.attention) }
    static var cpu: Color { Color(nsColor: Paint.shared.inks.cpu) }
    static var memory: Color { Color(nsColor: Paint.shared.inks.memory) }
    /// For a sign on top of one of the colors above.
    static var sign: Color { Color(nsColor: Paint.shared.inks.sign) }

    static let card = Color(nsColor: NSColor(light: NSColor(white: 0, alpha: 0.03), dark: NSColor(white: 1, alpha: 0.055)))
    static let hairline = Color(nsColor: NSColor(light: NSColor(white: 0, alpha: 0.07), dark: NSColor(white: 1, alpha: 0.08)))
    /// Behind code, a step darker than a card.
    static let code = Color(light: 0xF6F8FA, dark: 0x0D1117)

    init(light: UInt32, dark: UInt32) { self.init(nsColor: NSColor(light: light, dark: dark)) }
}

extension NSColor {
    /// How SwiftUI shows primary and secondary text on glass.
    static let primaryOnGlass = NSColor(light: .black, dark: .white)
    static let secondaryOnGlass = NSColor(light: .black.withAlphaComponent(0.67), dark: .white.withAlphaComponent(0.61))

    convenience init(light: UInt32, dark: UInt32) { self.init(light: NSColor(rgb: light), dark: NSColor(rgb: dark)) }

    convenience init(light: NSColor, dark: NSColor) {
        self.init(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    private convenience init(rgb: UInt32) {
        self.init(srgbRed: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255, alpha: 1)
    }
}

extension Code.Piece.Kind {
    /// The colors of GitHub, where the user sees the same file again.
    var color: Color {
        switch self {
        case .plain: .primary
        case .key: Color(light: 0x116329, dark: 0x7EE787)
        case .string: Color(light: 0x0A3069, dark: 0xA5D6FF)
        case .constant, .heading: Color(light: 0x0550AE, dark: 0x79C0FF)
        case .command: Color(light: 0x8250DF, dark: 0xD2A8FF)
        case .comment: Color(light: 0x59636E, dark: 0x9198A1)
        }
    }
}

extension MenuBarLayout.Gauge {
    var color: Color { self == .cpu ? .cpu : .memory }
    var symbol: String { self == .cpu ? "cpu" : "memorychip" }
    var title: String { self == .cpu ? "CPU" : "RAM" }
}

extension JobResult {
    var symbol: String {
        switch self {
        case .running: "circle.dotted"
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .stopped: "stop.circle.fill"
        case .skipped: "arrow.right.circle.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .running: .running
        case .success: .passed
        case .failure: .failed
        case .stopped, .skipped, .unknown: .secondary
        }
    }
}

/// The colored sign for how a job ended. A running one turns.
struct ResultIcon: View {
    var result: JobResult

    var body: some View {
        Image(systemName: result.symbol)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(result.color)
            .opacity(result == .running ? 0 : 1)
            .overlay { if result == .running { TurningRing(color: Paint.shared.inks.running).padding(0.5) } }
            .contentTransition(.symbolEffect(.replace))
            .accessibilityLabel(result.word)
    }
}

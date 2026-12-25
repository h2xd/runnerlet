import FilmStudio
import SwiftUI

/// The announcement at one moment, from the same drawings as the README.
/// Each scene is in a file of its own.
struct Film: View {
    typealias Start = FilmPlan.Scene
    typealias Beat = FilmPlan.Beat

    /// In seconds.
    var t: Double
    /// The pictures of the app, see `FilmParts.swift`.
    var parts: [String: NSImage]
    /// The menu bar item in four styles.
    var items: [NSImage]

    var body: some View {
        ZStack {
            Backdrop()
            scene(Start.mac, Start.limits) { macs }
            scene(Start.limits, Start.images) { limits }
            scene(Start.images, Start.menuBar) { images }
            scene(Start.menuBar, Start.otherMac) { menuBar }
            scene(Start.otherMac, Start.phone) { otherMac }
            scene(Start.phone, Start.points) { phone }
            scene(Start.points, Start.end) { points }
            scene(Start.end, FilmPlan.seconds + 1) { ending }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .light)
        .frame(width: FilmPlan.size.width, height: FilmPlan.size.height).clipped()
    }

    /// A scene is gone when the next one begins.
    @ViewBuilder private func scene(_ start: Double, _ end: Double, @ViewBuilder _ content: () -> some View) -> some View {
        if t >= start, t < end {
            let leave = smooth(part(t, end - 0.62, 0.6))
            content().compositingGroup().offset(y: -70 * leave).opacity(1 - Double(leave))
        }
    }
}

// MARK: Words

enum FilmType {
    static let huge = Face.title(104, 700), big = Face.title(84, 700), side = Face.title(64, 700), line = Face.title(52, 700)
    static let name = Face.title(34, 650), text = Face.text(42, 480), note = Face.text(28, 480), small = Face.text(27, 520), address = Face.text(40, 650)
}

extension Film {
    func words(
        _ text: String, _ font: Font, at start: Double, until end: Double = 99, tracking: CGFloat = 0, _ alignment: TextAlignment = .leading
    ) -> some View {
        let come = glide(part(t, start, 1.1)), leave = smooth(part(t, end - 0.5, 0.5))
        return Text(text).font(font).tracking(tracking).multilineTextAlignment(alignment).fixedSize()
            .offset(y: 34 * (1 - come) - 26 * leave).opacity(Double(smooth(part(t, start, 0.7)) * (1 - leave)))
    }

    func title(_ text: String, _ start: Double, until end: Double = 99) -> some View {
        words(text, FilmType.line, at: start, until: end, tracking: -0.6, .center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 88)
    }

    /// Words next to a window that needs the whole height.
    func side(_ text: String, _ start: Double, until end: Double = 99) -> some View {
        words(text, FilmType.side, at: start, until: end, tracking: -0.8).lineSpacing(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 110)
    }

    /// A picture of the app, as large as its window.
    func layer(_ name: String, _ size: CGSize) -> some View {
        Image(nsImage: parts[name]!).resizable().frame(width: size.width, height: size.height)
    }
}

// MARK: Moves, all from 0 to 1

func beat(_ n: Double) -> Double { FilmPlan.beat(n) }

func part(_ t: Double, _ start: Double, _ length: Double) -> CGFloat { CGFloat(min(max((t - start) / length, 0), 1)) }
/// Starts softly, and takes its time to arrive.
func glide(_ x: CGFloat) -> CGFloat { 1 - pow(1 - x * x * (3 - 2 * x), 2.2) }
/// Calm at both ends.
func smooth(_ x: CGFloat) -> CGFloat { x * x * x * (x * (x * 6 - 15) + 10) }
func mix(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat { a + (b - a) * x }

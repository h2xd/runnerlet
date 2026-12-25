import FilmStudio
import SwiftUI

/// One way of the pointer: when it starts, how long it takes, and where it ends.
struct Leg {
    var start: Double, length: Double, to: CGPoint
    init(_ start: Double, _ length: Double, _ to: CGPoint) { (self.start, self.length, self.to) = (start, length, to) }
}

/// The pointer of the Mac, large. A click makes it smaller for a moment and
/// sends out a ring.
struct Pointer: View {
    var t: Double
    var from: CGPoint
    var legs: [Leg]
    var clicks: [Double]
    /// While it drags something.
    var hold: ClosedRange<Double>?
    /// How much larger its picture is on the screen.
    var zoom: CGFloat

    private func place(_ t: Double) -> CGPoint {
        legs.reduce(from) { from, leg in
            let way = smooth(part(t, leg.start, leg.length)), bow = CGFloat(sin(Double(way) * .pi)) * 0.05
            return CGPoint(x: mix(from.x, leg.to.x, way) + (leg.to.y - from.y) * bow, y: mix(from.y, leg.to.y, way) - abs(leg.to.x - from.x) * bow)
        }
    }

    var body: some View {
        let down = clicks.map { ($0, $0 + 0.14) } + (hold.map { [($0.lowerBound, $0.upperBound)] } ?? [])
        let press = down.map { smooth(part(t, $0.0 - 0.09, 0.1)) - smooth(part(t, $0.1, 0.26)) }.reduce(0, +)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(down.enumerated()), id: \.offset) { _, click in ring(t - click.0, at: place(click.0)) }
            arrow.scaleEffect(3.5 / zoom * (1 - 0.16 * press), anchor: .topLeading).offset(x: place(t).x, y: place(t).y)
        }
    }

    private func ring(_ age: Double, at place: CGPoint) -> some View {
        let grow = part(age, 0, 0.85), size = (24 + 96 * glide(grow)) / zoom, fade = Double(1 - smooth(part(age, 0.12, 0.73)))
        return ZStack {
            Circle().fill(Color(0x0A6CFF, 0.30 * fade))
            Circle().strokeBorder(Color(0x0A6CFF, 0.95 * fade), lineWidth: 6 / zoom)
        }
        .frame(width: size, height: size).offset(x: place.x - size / 2, y: place.y - size / 2).opacity(age > 0 && age < 0.9 ? 1 : 0)
    }

    private var arrow: some View {
        Path { path in
            path.addLines([(0, 0), (0, 16.5), (3.8, 13), (6.3, 18.8), (9, 17.6), (6.6, 12), (11.8, 11.8)].map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
        }
        .fill(.black).stroke(.white, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round)).shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
        .frame(width: 14, height: 20, alignment: .topLeading)
    }
}

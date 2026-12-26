import SwiftUI

/// The Mac of the icon with a single job, which hatches in it. The view is
/// 824 of 244 parts of the scale wide, and higher, so that the job has room.
struct Nest: View {
    /// Half the length of the Mac, like that of `MacWithJobs`.
    var scale: CGFloat
    /// Whether the job is out, and only its shell is there.
    var isEmpty = false

    var body: some View {
        let unit = scale / 244, height = MacWithJobs.height
        let eye = Eye(scale: scale, center: CGPoint(x: 412 * unit, y: 594 * unit))
        ZStack {
            // The walls let some light through, too much of it on the pale plate.
            Path(eye.block(1.98, 0.43, from: 0.01, to: height)).fill(Color(0x9FC6FF))
            MacShell(eye: eye, unit: unit, height: height, room: 1.72, holeRadius: 0.30, radius: 0.44) { hole in
                Canvas { context, _ in
                    // The rim in front hides the shell, the one behind does not.
                    context.clip(to: Path(hole).union(Path(eye.block(1.12, 0.2, from: height, to: 3))))
                    Hatchling(eye: eye, isOut: isEmpty).draw(context)
                }
            }
            MacPorts(eye: eye, height: height, ports: MacWithJobs.ports)
        }
        .frame(width: 824 * unit, height: 1024 * unit)
    }
}

/// A job that looks out of its broken shell.
private struct Hatchling {
    let eye: Eye
    let isOut: Bool
    private let ground = MacWithJobs.ground, top: CGFloat = 1.44, thickness: CGFloat = 0.035
    private var shell: SoftBlock { SoftBlock(eye: eye, half: 0.54, light: Color(0xDCEAFF), middle: Color(0xB5D2FF), dark: Color(0x7DAEFB)) }

    func draw(_ context: GraphicsContext) {
        context.drawLayer { shadow in
            shadow.addFilter(.blur(radius: eye.scale * 0.081))
            shadow.translateBy(x: 0, y: eye.scale * 0.065)
            shadow.fill(shell.outline(height: ground), with: .color(Color(0x00226E, 0.55)))
        }
        let inside = SoftBlock.closed(shell.line(.front, inset: thickness, height: crack) + shell.line(.back, inset: thickness, height: crack))
        let box = inside.boundingRect
        context.fill(inside, with: .linearGradient(
            Gradient(colors: [Color(0x3F84F2), Color(0x1D5FDB)]), startPoint: CGPoint(x: 0, y: box.minY), endPoint: CGPoint(x: 0, y: box.maxY)))
        drawEdge(context, .back)
        if !isOut { SoftBlock.job(eye).drawJob(context, from: 0.2, to: top) }
        shell.drawWall(context, from: 0.2, to: crack)
        drawEdge(context, .front)
    }

    private func drawEdge(_ context: GraphicsContext, _ side: SoftBlock.Side) {
        let edge = SoftBlock.closed(shell.line(side, height: crack) + shell.line(side, inset: thickness, height: crack).reversed())
        context.fill(edge, with: .color(.white))
        context.stroke(edge, with: .color(.white), style: StrokeStyle(lineWidth: eye.scale * 0.006, lineJoin: .round))
    }

    /// The tips of the crack: where on the way around, and how far above or below its middle.
    private static let tips: [(turn: CGFloat, height: CGFloat)] = [
        (0, 0.052), (0.061, -0.073), (0.112, 0.068), (0.171, -0.060), (0.222, 0.066), (0.271, -0.063), (0.336, 0.065),
        (0.387, -0.066), (0.445, 0.070), (0.487, -0.058), (0.560, 0.056), (0.612, -0.068), (0.663, 0.056), (0.721, -0.066),
        (0.778, 0.075), (0.826, -0.066), (0.903, 0.063), (0.949, -0.069), (1, 0.052),
    ]

    /// How high the shell is, with tips that are a bit round.
    private func crack(_ turn: CGFloat) -> CGFloat {
        let near = (-5...5).map { step in
            let at = (turn + CGFloat(step) / 720 + 1).truncatingRemainder(dividingBy: 1)
            let next = Self.tips.firstIndex { $0.turn > at }!, (a, b) = (Self.tips[next - 1], Self.tips[next])
            return a.height + (b.height - a.height) * (at - a.turn) / (b.turn - a.turn)
        }
        return 0.9 + near.reduce(0, +) / CGFloat(near.count)
    }
}

/// The same job on its feet. The middle of the eye is the ground below it.
struct Walker {
    let eye: Eye

    func draw(_ context: GraphicsContext) {
        context.drawLayer { shadow in
            shadow.addFilter(.blur(radius: eye.scale * 0.09))
            shadow.fill(Path(eye.square(1.05, 0.3, x: 0.05, z: 0.05, height: 0)), with: .color(Color(0x00226E, 0.45)))
        }
        // One foot is on the ground in front, the other one just leaves it.
        foot(context, x: 0.23, z: 0.3, height: 0.05)
        foot(context, x: -0.2, z: 0.44, height: 0)
        SoftBlock.job(eye).drawJob(context, from: 0.3, to: 1.34)
    }

    private func foot(_ context: GraphicsContext, x: CGFloat, z: CGFloat, height: CGFloat) {
        let place = Eye(scale: eye.scale, center: eye.point(x: x, z: z, height: height))
        let foot = SoftBlock(eye: place, half: 0.15, light: Color(0xDCEAFF), middle: Color(0xB5D2FF), dark: Color(0x7DAEFB))
        foot.drawWall(context, from: 0) { _ in 0.14 }
        foot.drawTop(context, height: 0.2, round: 0.06)
    }
}

/// A block with round corners and a soft upper edge, in the middle of a Mac.
private struct SoftBlock {
    let eye: Eye
    /// Half of its side.
    let half: CGFloat
    /// The wall from the left to the right.
    let light: Color, middle: Color, dark: Color

    enum Side { case front, back }

    /// 2 is a circle, and more is more like a square.
    private static let squareness: CGFloat = 4.4

    static func closed(_ points: [CGPoint]) -> Path { Path { $0.addLines(points); $0.closeSubpath() } }

    /// One half of the outline. The front goes from the right end to the left
    /// one, and the back goes on from there. `height` gets the part of the turn.
    func line(_ side: Side, inset: CGFloat = 0, height: (CGFloat) -> CGFloat) -> [CGPoint] {
        let start = side == .front ? -0.125 : 0.375
        return (0...360).map { step in
            let turn = start + CGFloat(step) / 720, (x, z) = (cos(turn * 2 * .pi), sin(turn * 2 * .pi))
            let reach = (half - inset) / pow(pow(abs(x), Self.squareness) + pow(abs(z), Self.squareness), 1 / Self.squareness)
            return eye.point(x: x * reach, z: z * reach, height: height(turn))
        }
    }

    /// The body of a job that is alive.
    static func job(_ eye: Eye) -> SoftBlock {
        SoftBlock(eye: eye, half: 0.486, light: Color(0xE8F1FF), middle: Color(0xCFE1FF), dark: Color(0x9CC2FF))
    }

    /// With two eyes, like the ports of the Mac.
    func drawJob(_ context: GraphicsContext, from low: CGFloat, to top: CGFloat) {
        drawWall(context, from: low) { _ in top - 0.045 }
        drawTop(context, height: top, round: 0.065)
        for x in [-0.092, 0.178] {
            context.fill(onFace(CGSize(width: 0.108, height: 0.216), x: x, height: top - 0.28), with: .color(Color(0x1C6DF2)))
        }
    }

    func outline(inset: CGFloat = 0, height: CGFloat) -> Path {
        Self.closed(line(.front, inset: inset) { _ in height } + line(.back, inset: inset) { _ in height })
    }

    func drawWall(_ context: GraphicsContext, from low: CGFloat, to high: (CGFloat) -> CGFloat) {
        context.fill(Self.closed(line(.front, height: high) + line(.front) { _ in low }.reversed()), with: paint())
    }

    /// Many thin layers, each a bit smaller and whiter than the one below it.
    func drawTop(_ context: GraphicsContext, height: CGFloat, round: CGFloat) {
        for step in 0...90 {
            let angle = CGFloat(step) / 90 * .pi / 2
            let layer = outline(inset: round * (1 - cos(angle)), height: height - round * (1 - sin(angle)))
            context.fill(layer, with: paint(white: pow(sin(angle), 1.3)))
        }
    }

    /// A spot on the wall that faces left, bent like it, `x` from its middle.
    func onFace(_ size: CGSize, x: CGFloat, height: CGFloat) -> Path {
        Self.closed((0..<120).map { step in
            let angle = CGFloat(step) / 120 * 2 * .pi, round: CGFloat = 2.6
            let reach = 1 / pow(pow(abs(cos(angle)), round) + pow(abs(sin(angle)), round), 1 / round)
            let across = x + cos(angle) * reach * size.width / 2
            let out = half * pow(1 - pow(abs(across / half), Self.squareness), 1 / Self.squareness)
            return eye.point(x: across, z: out, height: height + sin(angle) * reach * size.height / 2)
        })
    }

    private func paint(white: CGFloat = 0) -> GraphicsContext.Shading {
        let box = outline(height: 0).boundingRect
        let stops = [(light, 0.26), (middle, 0.52), (dark, 0.84)].map { color, place in
            Gradient.Stop(color: color.mix(with: .white, by: white, in: .device), location: place)
        }
        return .linearGradient(Gradient(stops: stops), startPoint: CGPoint(x: box.minX, y: 0), endPoint: CGPoint(x: box.maxX, y: 0))
    }
}

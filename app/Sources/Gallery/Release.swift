import SwiftUI

// The picture of a release. How to make the next one is in
// .claude/skills/make-release/SKILL.md.

/// Every release has a name and a drawing that nobody else has. The newest is
/// the one that `scripts/pictures.sh release` draws.
struct Release {
    var number: String
    /// One or two short lines.
    var name: [String]
    var art: AnyView

    static let newest = Release(number: "0.1.0", name: ["The birth", "of the app."], art: AnyView(Birth()))
}

struct ReleasePicture: View {
    static let size = CGSize(width: 1280, height: 640)
    var release: Release

    var body: some View {
        ZStack {
            Backdrop()
            release.art.frame(width: Self.size.width, height: Self.size.height)
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: -4) {
                    ForEach(release.name, id: \.self) { Text($0).font(Face.title(76, 700)).tracking(-1.2) }
                }
                Text("Runnerlet \(release.number)").font(Face.text(32, 560))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 84)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }
}

/// 0.1.0: a job hatches, and its Mac looks on.
struct Birth: View {
    var body: some View {
        ZStack {
            MacWithJobs(scale: 138, jobs: [.back, .left, .right, .front]).position(x: 1074, y: 206)
            Hatching(scale: 272).position(x: 826, y: 392)
        }
    }
}

/// A job that sits in its shell, with a piece of it on its head.
struct Hatching: View {
    /// The same as that of a Mac next to it.
    var scale: CGFloat
    private let side: CGFloat = 0.86, radius: CGFloat = 0.25, rim: CGFloat = 0.33
    private var unit: CGFloat { scale / 244 }

    var body: some View {
        let size = CGSize(width: scale * 2, height: scale * 2)
        let eye = Eye(scale: scale, center: CGPoint(x: size.width / 2, y: size.height * 0.72))
        ZStack {
            Path(eye.square(side * 1.04, radius, height: 0)).fill(Color(0x00226E, 0.55)).blur(radius: 18 * unit).offset(y: 14 * unit)
            half(eye, isBack: true).fill(down(Color(0x1E5FD6), Color(0x3C82F0)))
            child(eye)
            half(eye, isBack: false).fill(Self.shell)
            edge(eye).stroke(.white, style: StrokeStyle(lineWidth: 6 * unit, lineCap: .round, lineJoin: .round))
            hat(eye)
        }
        .frame(width: size.width, height: size.height)
    }

    private static let shell = across((Color(0xD5E6FF), 0.28), (Color(0xAACBFF), 0.50), (Color(0x7FB0FC), 0.74))

    private func child(_ eye: Eye) -> some View {
        let side = side - 0.12, height: CGFloat = 0.80
        let whole = Path(eye.block(side, radius - 0.05, from: 0.04, to: height)), top = Path(eye.square(side, radius - 0.05, height: height))
        return ZStack {
            whole.fill(across((Color(0xFFFFFF), 0.30), (Color(0xE1EDFF), 0.50), (Color(0xB4D2FF), 0.72)))
            top.fill(.white)
            ForEach([-0.07, 0.15], id: \.self) { x in
                Path(onFront(eye, side, CGSize(width: 0.088, height: 0.2), x: x, height: 0.555)).fill(Color(0x1C6DF2))
            }
        }
    }

    /// Like `Eye.onFront`, for a block that is not as large as the Mac.
    private func onFront(_ eye: Eye, _ side: CGFloat, _ size: CGSize, x: CGFloat, height: CGFloat) -> CGPath {
        let middle = eye.point(x: 0, z: side / 2, height: height), mac = eye.point(x: 0, z: 1, height: height)
        var move = CGAffineTransform(translationX: middle.x - mac.x, y: middle.y - mac.y)
        return eye.onFront(size, x: x, height: height).copy(using: &move)!
    }

    /// Where the shell broke, along the round outline that it has at that height.
    /// The front half goes from the left to the right, the back half too.
    private func crack(_ eye: Eye, height: CGFloat, isBack: Bool, teeth: Int, depth: CGFloat) -> [CGPoint] {
        let ring = eye.square(side, radius, height: height), box = ring.boundingBoxOfPath
        return (0...teeth).map { tooth in
            // Close to the two ends the outline is steep, so the steps there are smaller.
            let turn = CGFloat(tooth) / CGFloat(teeth) * .pi
            let x = box.midX - cos(turn) * box.width / 2 * 0.998
            let y = Self.edge(of: ring, x: x, isBack: isBack)
            let isEnd = tooth == 0 || tooth == teeth
            return CGPoint(x: x, y: y - (isEnd ? 0 : tooth.isMultiple(of: 2) ? depth : -depth) * scale * 0.5)
        }
    }

    /// The highest or the lowest point of an outline at one place.
    private static func edge(of ring: CGPath, x: CGFloat, isBack: Bool) -> CGFloat {
        let box = ring.boundingBoxOfPath
        var (inside, outside) = (box.midY, isBack ? box.minY - 1 : box.maxY + 1)
        for _ in 0..<24 {
            let middle = (inside + outside) / 2
            if ring.contains(CGPoint(x: x, y: middle)) { inside = middle } else { outside = middle }
        }
        return inside
    }

    private func half(_ eye: Eye, isBack: Bool) -> Path {
        let base = eye.block(side, radius, from: 0, to: rim)
        let line = crack(eye, height: rim, isBack: isBack, teeth: 10, depth: 0.10), box = base.boundingBoxOfPath
        let below = CGMutablePath()
        below.addLines(between: [CGPoint(x: box.minX - 9, y: box.maxY + 9), CGPoint(x: box.minX - 9, y: line[0].y)] + line
            + [CGPoint(x: box.maxX + 9, y: line.last!.y), CGPoint(x: box.maxX + 9, y: box.maxY + 9)])
        below.closeSubpath()
        return Path(eye.block(side, radius, from: 0, to: rim + 0.3).intersection(below))
    }

    private func edge(_ eye: Eye) -> Path { Path { $0.addLines(crack(eye, height: rim, isBack: false, teeth: 10, depth: 0.10)) } }

    /// A small piece of the shell, a bit to the side.
    private func hat(_ eye: Eye) -> some View {
        let small = side * 0.66, corner = radius * 0.72, low: CGFloat = 0.80, high: CGFloat = 0.97
        let piece = Hatching.piece(eye, small, corner, low: low, high: high, scale: scale)
        return ZStack {
            piece.fill(Self.shell).shadow(color: Color(0x00226E, 0.30), radius: 7 * unit, y: 6 * unit)
            Path(eye.square(small, corner, height: high)).fill(down(Color(0xF7FAFF), Color(0xE4EFFF)))
        }
        .rotationEffect(.degrees(9), anchor: .init(x: 0.5, y: 0.3)).offset(x: 0.05 * scale, y: -0.015 * scale)
    }

    private static func piece(_ eye: Eye, _ side: CGFloat, _ radius: CGFloat, low: CGFloat, high: CGFloat, scale: CGFloat) -> Path {
        let ring = eye.square(side, radius, height: low), box = ring.boundingBoxOfPath, teeth = 7
        let line = (0...teeth).map { tooth in
            let x = box.midX - cos(CGFloat(tooth) / CGFloat(teeth) * .pi) * box.width / 2 * 0.998
            return CGPoint(x: x, y: edge(of: ring, x: x, isBack: false) + (tooth.isMultiple(of: 2) ? -0.035 : 0.035) * scale)
        }
        let above = CGMutablePath()
        above.addLines(between: [CGPoint(x: box.minX - 9, y: box.minY - scale)] + [CGPoint(x: box.minX - 9, y: line[0].y)] + line
            + [CGPoint(x: box.maxX + 9, y: line.last!.y), CGPoint(x: box.maxX + 9, y: box.minY - scale)])
        above.closeSubpath()
        return Path(eye.block(side, radius, from: low - 0.2, to: high).intersection(above))
    }
}

func saveRelease() throws {
    let renderer = ImageRenderer(content: ReleasePicture(release: .newest))
    renderer.scale = 2
    if let image = renderer.cgImage { try save(image, Release.newest.number) }
}

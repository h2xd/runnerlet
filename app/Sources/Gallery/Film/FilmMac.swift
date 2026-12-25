import SwiftUI

/// The Mac of the icon, with jobs at any height above their places. Each job is
/// one piece with one color, also while half of it is still above the rim.
struct FilmMac: View {
    var scale: CGFloat
    /// Jobs along one side.
    var count = 2
    var height: CGFloat = 0.8
    /// From the back to the front. Nil is a free place.
    var lifts: [CGFloat?]

    private let ground = MacWithJobs.ground, gap: CGFloat = 0.13, room: CGFloat = 1.72, holeRadius: CGFloat = 0.30
    private var side: CGFloat { (room - CGFloat(count + 1) * gap) / CGFloat(count) }
    private var jobRadius: CGFloat { count == 2 ? 0.17 : 0.11 }
    private var unit: CGFloat { scale / 244 }
    private var eye: Eye { Eye(scale: scale, center: CGPoint(x: 412 * unit, y: 494 * unit)) }

    /// The places from the back to the front, from the left to the right.
    private var places: [CGPoint] {
        let step = side + gap, first = -step * CGFloat(count - 1) / 2
        return (0..<count * count).map { (column: $0 % count, row: $0 / count) }
            .sorted { ($0.column + $0.row, $0.column) < ($1.column + $1.row, $1.column) }
            .map { CGPoint(x: first + CGFloat($0.column) * step, y: first + CGFloat($0.row) * step) }
    }

    private struct Job: Identifiable { var id: Int; var place: CGPoint; var lift: CGFloat }

    var body: some View {
        let jobs = zip(places, lifts).enumerated().compactMap { id, job in job.1.map { Job(id: id, place: job.0, lift: $0) } }
        ZStack {
            MacShell(eye: eye, unit: unit, height: height, room: room, holeRadius: holeRadius, radius: 0.44) { hole in
                ZStack {
                    ForEach(jobs) { job in
                        Path(eye.square(side, jobRadius, x: job.place.x, z: job.place.y, height: ground))
                            .fill(Color(0x00226E, 0.5 * min(job.lift / 0.3, 1) * max(1 - job.lift / 2.6, 0))).blur(radius: 9 * unit)
                    }
                }
                .clipShape(Path(hole))
                // Only the front of the rim can hide a job. So a job may show in the
                // hole and everywhere above it, and is always drawn in one piece.
                ZStack { ForEach(jobs) { draw($0) } }.clipShape(Path(hole.union(eye.block(room, holeRadius, from: height, to: height + 6))))
            }
            ports
        }
        .frame(width: 824 * unit, height: 824 * unit)
    }

    /// White in the light above the Mac, and blue in its shade.
    private func draw(_ job: Job) -> some View {
        let inside = 1 - smooth(min(job.lift / 1.1, 1))
        let walls = Path(eye.block(side, jobRadius, x: job.place.x, z: job.place.y, from: ground + job.lift, to: height + job.lift))
        let top = Path(eye.square(side, jobRadius, x: job.place.x, z: job.place.y, height: height + job.lift))
        return ZStack {
            walls.fill(across((Color(0xE6F0FF), 0.30), (Color(0xC4DBFF), 0.50), (Color(0x8FBAFC), 0.72)))
                .shadow(color: .shade.opacity(0.9 * inside), radius: 12 * unit, y: 6 * unit)
            walls.fill(across((Color(0x5E9EFC), 0.34), (Color(0x3B80F2), 0.66))).opacity(inside)
            top.fill(down(.white, Color(0xE9F3FF)))
            top.stroke(down(.white.opacity(0.1), .white.opacity(0.55)), lineWidth: 6 * unit).clipShape(top)
        }
    }

    private var ports: some View {
        let isMini = count == 2
        let (port, light) = (CGSize(width: isMini ? 0.06 : 0.045, height: isMini ? 0.15 : 0.12), CGSize(width: isMini ? 0.075 : 0.055, height: isMini ? 0.075 : 0.055))
        let slot = CGSize(width: 0.34, height: 0.035)
        let all: [(size: CGSize, x: CGFloat)] = isMini ? [(port, -0.46), (port, -0.28), (light, 0.40)] : [(port, -0.52), (port, -0.40), (slot, -0.10), (light, 0.46)]
        return MacPorts(eye: eye, height: height, ports: all)
    }
}

// MARK: Falling jobs

/// From the top to the floor.
let fallLength = 0.86

/// How high a job is that falls from `top` and bounces twice.
func fall(_ t: Double, _ start: Double, from top: CGFloat = 3.1) -> CGFloat? {
    if t < start { return nil }
    let long = fallLength
    let x = part(t, start, long)
    if x < 1 { return top * (1 - x * x) }
    var from = start + long
    for (high, length) in [(CGFloat(0.13), 0.26), (0.03, 0.14)] {
        let y = part(t, from, length)
        if y < 1 { return high * 4 * y * (1 - y) }
        from += length
    }
    return 0
}

/// How far the Mac goes down after jobs landed.
func push(_ t: Double, _ starts: [Double], _ size: CGFloat = 11) -> CGFloat {
    starts.map { start in
        let x = t - start - fallLength
        return x < 0 ? 0 : size * CGFloat(exp(-8 * x) * sin(17 * x))
    }.reduce(0, +)
}

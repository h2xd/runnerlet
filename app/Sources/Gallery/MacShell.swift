import SwiftUI

/// The empty Mac of the icon. Its jobs are drawn on the far part of the rim, and
/// the near part is drawn on them.
struct MacShell<Jobs: View>: View {
    let eye: Eye
    /// Lines and shadows are measured in the icon.
    let unit: CGFloat
    let height: CGFloat
    /// The side of the hole for the jobs, seen from its own middle.
    let room: CGFloat
    let holeRadius: CGFloat
    let radius: CGFloat
    /// Gets the outline of the hole.
    @ViewBuilder let jobs: (CGPath) -> Jobs

    var body: some View {
        let outline = eye.square(2, radius, height: height), hole = eye.square(room, holeRadius, height: height)
        let shell = eye.block(2, radius, from: 0, to: height).subtracting(hole)
        let floor = eye.square(room, holeRadius, height: MacWithJobs.ground).intersection(hole)
        // The two walls behind the jobs end at this line, and the two in front begin.
        let box = outline.boundingBoxOfPath, middle = box.midY.rounded()
        // One point of overlap, so that the rim shows no seam.
        let front = CGPath(rect: CGRect(x: box.minX - 500, y: middle - 1, width: box.width + 1000, height: 1500), transform: nil)
        ZStack {
            Path(shell.union(hole)).fill(Color.shade).blur(radius: 26 * unit).offset(y: 34 * unit)
            Path(shell).fill(across((Color(0xFFFFFF, 0.93), 0.30), (Color(0xFFFFFF, 0.80), 0.50), (Color(0xFFFFFF, 0.58), 0.70)))
            Path(shell.union(hole)).stroke(down(.white.opacity(0), .white.opacity(0.7)), lineWidth: 5 * unit).clipShape(Path(shell))
            Path(hole).fill(across((.hollow.opacity(0.55), 0.46), (.hollow.opacity(0.40), 0.54)))
            Path(floor).fill(Color.hollow.opacity(0.70))
            Path(outline.subtracting(hole)).fill(.white)
            jobs(hole)
            Path(outline.subtracting(hole).intersection(front)).fill(.white)
                .shadow(color: .shade.opacity(0.75), radius: 11 * unit, y: 9 * unit).clipShape(Path(front))
        }
    }
}

/// The holes and the light at the front of a Mac, each with its place.
struct MacPorts: View {
    let eye: Eye
    let height: CGFloat
    let ports: [(size: CGSize, x: CGFloat)]

    var body: some View {
        ForEach(ports, id: \.x) { port in
            Path(eye.onFront(port.size, x: port.x, height: height * 0.44)).fill(Color(0x1C6DF2))
        }
    }
}

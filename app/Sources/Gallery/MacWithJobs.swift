import SwiftUI

/// The places for jobs in a Mac, from the back to the front.
enum Spot: CaseIterable { case back, left, right, front }

/// The Mac of the icon, with room for four jobs in its open top. The view is a
/// square like the plate of the icon, and a bit larger than the Mac.
struct MacWithJobs: View {
    /// Half the length of the Mac, as it lies on the ground. The icon has 244.
    var scale: CGFloat
    var jobs: [Spot] = [.back, .left, .front]
    /// A job above the free place to the right, and how high.
    var arriving: CGFloat?
    /// Places where a job was.
    var gone: [Spot] = []
    /// Larger, with thick walls and without the ports, for the smallest sizes.
    var isSmall = false

    static let height: CGFloat = 0.8
    /// Where the jobs stand.
    static let ground: CGFloat = 0.1
    /// One job, seen from its own middle.
    static let jobSide: CGFloat = 0.665
    /// Each corner has the center of the one inside it. So the gap around a
    /// job is the same in the corners.
    static let jobRadius: CGFloat = 0.17
    private var wall: CGFloat { isSmall ? 0.17 : 0.14 }
    /// Between two jobs, and between a job and a wall.
    private var gap: CGFloat { isSmall ? 0.17 : 0.13 }
    private var room: CGFloat { 2 - 2 * wall }
    private var holeRadius: CGFloat { Self.jobRadius + gap }
    private var side: CGFloat { (room - 3 * gap) / 2 }
    private var unit: CGFloat { scale / 244 }
    private var eye: Eye { Eye(scale: (isSmall ? 282 : 244) * unit, center: CGPoint(x: 412 * unit, y: (isSmall ? 506 : 494) * unit)) }

    var body: some View {
        ZStack {
            MacShell(eye: eye, unit: unit, height: Self.height, room: room, holeRadius: holeRadius, radius: holeRadius + wall) { hole in
                content.clipShape(Path(hole))
            }
            if !isSmall { MacPorts(eye: eye, height: Self.height, ports: Self.ports) }
            if let arriving { above(arriving) }
        }
        .frame(width: 824 * unit, height: 824 * unit)
    }

    private var content: some View {
        ZStack {
            ForEach(gone, id: \.self) { spot in
                let place = place(spot)
                Path(eye.square(side, Self.jobRadius, x: place.x, z: place.y, height: Self.height))
                    .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 7 * unit, lineCap: .round, dash: [20 * unit, 18 * unit]))
            }
            ForEach(Spot.allCases.filter(jobs.contains), id: \.self) { spot in
                let place = place(spot)
                let top = Path(eye.square(side, Self.jobRadius, x: place.x, z: place.y, height: Self.height))
                // Darker than the top, or the gaps in front of a job look smaller than those behind it.
                Path(eye.block(side, Self.jobRadius, x: place.x, z: place.y, from: Self.ground, to: Self.height))
                    .fill(across((Color(0x5E9EFC), 0.34), (Color(0x3B80F2), 0.66)))
                    .shadow(color: .shade.opacity(0.9), radius: 12 * unit, y: 6 * unit)
                top.fill(down(.white, Color(0xE9F3FF)))
                top.stroke(down(.white.opacity(0.1), .white.opacity(0.55)), lineWidth: 6 * unit).clipShape(top)
            }
        }
    }

    private func above(_ height: CGFloat) -> some View {
        let place = place(.right)
        return ZStack {
            Path(eye.square(side, Self.jobRadius, x: place.x, z: place.y, height: Self.ground))
                .fill(Color(0x00226E, 0.45)).blur(radius: 10 * unit)
                .clipShape(Path(eye.square(room, holeRadius, height: Self.height)))
            JobAlone(scale: scale).position(eye.point(x: place.x, z: place.y, height: Self.height + height))
        }
    }

    private func place(_ spot: Spot) -> CGPoint {
        let step = (side + gap) / 2
        return switch spot {
        case .back: CGPoint(x: -step, y: -step)
        case .left: CGPoint(x: -step, y: step)
        case .right: CGPoint(x: step, y: -step)
        case .front: CGPoint(x: step, y: step)
        }
    }

    static let ports: [(size: CGSize, x: CGFloat)] = {
        let (port, light) = (CGSize(width: 0.06, height: 0.15), CGSize(width: 0.075, height: 0.075))
        return [(port, -0.46), (port, -0.28), (light, 0.40)]
    }()
}

/// A job outside of the Mac. Its walls are white like those of the Mac. The
/// middle of the view is the middle of its bottom.
struct JobAlone: View {
    /// The same as that of the Mac next to it.
    var scale: CGFloat
    var height: CGFloat = 0.6
    private var unit: CGFloat { scale / 244 }

    var body: some View {
        let width = scale * 1.1, room = scale * 2
        let eye = Eye(scale: scale, center: CGPoint(x: width / 2, y: room / 2))
        let top = Path(eye.square(MacWithJobs.jobSide, MacWithJobs.jobRadius, height: height))
        let whole = Path(eye.block(MacWithJobs.jobSide, MacWithJobs.jobRadius, from: 0, to: height))
        ZStack {
            whole.fill(Color.shade).blur(radius: 14 * unit).offset(y: 16 * unit)
            whole.fill(across((Color(0xE6F0FF), 0.30), (Color(0xC4DBFF), 0.50), (Color(0x8FBAFC), 0.72)))
            top.fill(down(.white, Color(0xF1F7FF)))
        }
        .frame(width: width, height: room)
    }
}

struct AppIconArt: View {
    var isSmall = false

    var body: some View {
        let plate = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            plate.fill(down(.plateTop, .plateBottom))
            MacWithJobs(scale: 244, isSmall: isSmall)
            plate.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.5), location: 0), .init(color: .white.opacity(0.06), location: 0.45), .init(color: .white.opacity(0.28), location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 5)
        }
        .frame(width: 824, height: 824)
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 14, y: 10)
        .frame(width: 1024, height: 1024)
    }
}

/// For the page on the iPhone. iOS rounds the corners itself.
struct PhoneIconArt: View {
    var body: some View {
        ZStack {
            Rectangle().fill(down(.plateTop, .plateBottom))
            MacWithJobs(scale: 244)
        }
        .frame(width: 824, height: 824)
    }
}

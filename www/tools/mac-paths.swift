// Writes the Mac of the app icon as SVG paths, for src/components/LivingMac.astro:
//   swiftc -parse-as-library ../app/Sources/Gallery/Eye.swift tools/mac-paths.swift -o /tmp/mac-paths && /tmp/mac-paths > src/data/mac.json
// The numbers are those of ../app/Sources/Gallery/MacWithJobs.swift.
import SwiftUI

func data(_ path: CGPath) -> String {
    var text = ""
    func number(_ value: CGFloat) -> String {
        let short = (value * 10).rounded() / 10
        return short == short.rounded() ? String(Int(short)) : String(Double(short))
    }
    path.applyWithBlock { element in
        let points = element.pointee.points
        func list(_ count: Int) -> String { (0..<count).map { number(points[$0].x) + " " + number(points[$0].y) }.joined(separator: " ") }
        switch element.pointee.type {
        case .moveToPoint: text += "M" + list(1)
        case .addLineToPoint: text += "L" + list(1)
        case .addQuadCurveToPoint: text += "Q" + list(2)
        case .addCurveToPoint: text += "C" + list(3)
        case .closeSubpath: text += "Z"
        @unknown default: break
        }
    }
    return text
}

@main enum Main {
    static func main() throws {
        let eye = Eye(scale: 244, center: CGPoint(x: 412, y: 494))
        let height: CGFloat = 0.8, ground: CGFloat = 0.1, wall: CGFloat = 0.14, gap: CGFloat = 0.13, jobRadius: CGFloat = 0.17
        let room = 2 - 2 * wall, holeRadius = jobRadius + gap, radius = holeRadius + wall, side = (room - 3 * gap) / 2, step = (side + gap) / 2
        let outline = eye.square(2, radius, height: height), hole = eye.square(room, holeRadius, height: height)
        let shell = eye.block(2, radius, from: 0, to: height).subtracting(hole)
        let box = outline.boundingBoxOfPath
        let front = CGPath(rect: CGRect(x: box.minX - 500, y: box.midY - 1, width: box.width + 1000, height: 1500), transform: nil)
        let places: [(CGFloat, CGFloat)] = [(-step, -step), (-step, step), (step, -step), (step, step)]
        let jobs = places.map { x, z in
            [
                "walls": data(eye.block(side, jobRadius, x: x, z: z, from: ground, to: height)),
                "top": data(eye.square(side, jobRadius, x: x, z: z, height: height)),
                "place": data(eye.square(side, jobRadius, x: x, z: z, height: ground)),
                "room": data(eye.block(side + 0.01, jobRadius, x: x, z: z, from: ground, to: height + 1)),
            ]
        }
        let port = CGSize(width: 0.06, height: 0.15), light = CGSize(width: 0.075, height: 0.075)
        let result: [String: Any] = [
            "shell": data(shell), "whole": data(shell.union(hole)), "hole": data(hole),
            "floor": data(eye.square(room, holeRadius, height: ground).intersection(hole)),
            "rim": data(outline.subtracting(hole)), "frontRim": data(outline.subtracting(hole).intersection(front)),
            "above": data(hole.union(eye.block(room, holeRadius, from: height, to: height + 1))),
            "eyes": [-0.46, -0.28].map { data(eye.onFront(port, x: $0, height: height * 0.44)) },
            "light": data(eye.onFront(light, x: 0.40, height: height * 0.44)),
            "jobs": jobs, "oneHeight": Double(eye.point(x: 0, z: 0, height: 0).y - eye.point(x: 0, z: 0, height: 1).y),
        ]
        print(String(data: try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
    }
}

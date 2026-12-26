import AppKit
import SwiftUI

// The picture of a release. How to make the next one is in
// .claude/skills/make-release/SKILL.md.

/// Every release has a name and a drawing that nobody else has. The newest is
/// the one that `scripts/pictures.sh release` draws.
struct Release {
    var number: String
    /// One or two short lines.
    var name: [String]

    static let newest = Release(number: "0.2.0", name: ["The first", "steps."])
}

/// 0.2.0: the job that hatched in 0.1.0 leaves its shell in the Mac and walks.
struct FirstSteps: View {
    static let size = CGSize(width: 1280, height: 640)
    private let scale: CGFloat = 142
    /// The middle of the Mac on the ground.
    private let mac = CGPoint(x: 1010, y: 300)
    /// How far the job came, in halves of the Mac.
    private let way: CGFloat = 3.25

    var body: some View {
        let unit = scale / 244, eye = Eye(scale: scale, center: mac)
        ZStack {
            Backdrop(isPale: true)
            Canvas { context, _ in
                for step in 0..<5 {
                    let foot = eye.square(0.2, 0.09, x: step.isMultiple(of: 2) ? -0.2 : 0.2, z: 1.42 + CGFloat(step) * 0.29, height: 0)
                    context.fill(Path(foot), with: .color(Color(0x0A5CF5, 0.16 + 0.05 * CGFloat(step))))
                }
            }
            Nest(scale: scale, isEmpty: true).position(x: mac.x, y: mac.y - 82 * unit)
            Canvas { context, _ in Walker(eye: Eye(scale: scale, center: eye.point(x: 0, z: way, height: 0))).draw(context) }
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: -4) {
                    ForEach(Release.newest.name, id: \.self) { Text($0).font(Face.title(80, 700)).tracking(-1.2) }
                }
                Text("Runnerlet \(Release.newest.number)").font(Face.text(32, 560))
            }
            .foregroundStyle(Color(0x0A2A6E))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, 84).padding(.top, 96)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }
}

func saveRelease() throws {
    let renderer = ImageRenderer(content: FirstSteps())
    renderer.scale = 2
    if let image = renderer.cgImage { try save(image, Release.newest.number) }
}

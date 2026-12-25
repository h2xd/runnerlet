import AppKit
@testable import RunnerKit
@testable import RunnerUI
import SwiftUI

// The picture of a release. How to make the next one is in
// .claude/skills/make-release/SKILL.md.

/// Every release has a name and a drawing that nobody else has. The newest is
/// the one that `scripts/pictures.sh release` draws.
struct Release {
    var number: String
    /// One or two short lines.
    var name: [String]

    static let newest = Release(number: "0.1.0", name: ["The birth", "of the app."])
}

/// 0.1.0: the panel of the app, and a Mac in which the first job hatches.
struct Birth: View {
    static let size = CGSize(width: 1280, height: 640)
    /// The panel is drawn in its own size on a smaller plate, which then grows to the whole picture.
    static let plate = CGSize(width: 984, height: 492)
    static let place = CGRect(x: 584, y: 34, width: PanelView.width + 2 * PanelView.margin, height: 430)
    var plateWithPanel: NSImage

    var body: some View {
        let growth = Self.size.width / Self.plate.width, panel = Self.place.applying(CGAffineTransform(scaleX: growth, y: growth))
        ZStack {
            Backdrop(isPale: true)
            Image(nsImage: plateWithPanel).resizable().interpolation(.high).mask {
                // The shadow of the panel ends at the edge of its window, so it fades out there.
                RoundedRectangle(cornerRadius: 40).frame(width: panel.width - 22, height: panel.height + 20).blur(radius: 6)
                    .position(x: panel.midX, y: panel.midY)
            }
            Nest(scale: 98).position(x: 636, y: 470)
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: -4) {
                    ForEach(Release.newest.name, id: \.self) { Text($0).font(Face.title(70, 700)).tracking(-1.1) }
                }
                Text("Runnerlet \(Release.newest.number)").font(Face.text(32, 560))
            }
            .foregroundStyle(Color(0x0A2A6E))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.leading, 84).padding(.top, 120)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }
}

func saveRelease(_ model: AppModel) async throws {
    let before = model.settings.value
    defer { model.settings.value = before }
    model.settings.value.hiddenHint = model.link?.snapshot?.limitsHint?.topic
    for row in before.panel.rows.indices where before.panel.rows[row].section == .recent { model.settings.value.panel.rows[row].shown = false }
    let plate = try await draw("release", .aqua, Birth.plate, {
        viewWindow(Birth.plate, ZStack(alignment: .topLeading) {
            Backdrop(isPale: true)
            PanelView(model: model).frame(width: Birth.place.width).offset(x: Birth.place.minX, y: Birth.place.minY)
        })
    }, ready: settle)
    let renderer = ImageRenderer(content: Birth(plateWithPanel: plate))
    renderer.scale = 2
    if let image = renderer.cgImage { try save(image, Release.newest.number) }
}

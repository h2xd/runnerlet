import AppKit
import SwiftUI

/// The picture in the window that opens with the .dmg file.
struct DiskImageArt: View {
    static let size = CGSize(width: 660, height: 440)
    /// `DiskWindow` tells Finder these places and sizes. Finder writes the names below the icons
    /// in black, also in Dark Mode, so the white card has to be behind them too.
    static let app = CGPoint(x: 194, y: 204), folder = CGPoint(x: 466, y: 204)
    static let iconSize: CGFloat = 128, textSize: CGFloat = 14

    var body: some View {
        let middle = Self.size.width / 2
        ZStack {
            Rectangle().fill(down(.plateTop, .plateBottom))
            Text("Drag Runnerlet into Applications.").font(Face.title(23, 650)).tracking(-0.3).position(x: middle, y: 59)
            Color.clear.frame(width: 540, height: 226).card(30).position(x: middle, y: 222)
            HStack(spacing: 8) {
                ForEach(0..<3) { step in
                    RoundedRectangle(cornerRadius: 5, style: .continuous).frame(width: 15, height: 15).opacity([0.3, 0.6, 1][step])
                }
                Image(systemName: "chevron.right").font(.system(size: 21, weight: .heavy))
            }
            // The folder is wider than the app, so the middle of the gap is a little to the left.
            .foregroundStyle(Color.plateBottom).position(x: middle - 3, y: Self.app.y)
            Text("macOS blocks it the first time. Allow it in System Settings,\nunder Privacy & Security, with Open Anyway.")
                .font(Face.text(14, 520)).lineSpacing(4).multilineTextAlignment(.center).position(x: middle, y: 387)
        }
        .foregroundStyle(.white)
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

/// The same with the icons and names of Finder, to look at it without a window on the screen.
private struct DiskPreview: View {
    var body: some View {
        DiskImageArt().overlay {
            item("Runnerlet", "dist/Runnerlet.app", DiskImageArt.app)
            item("Applications", "/Applications", DiskImageArt.folder)
        }
    }

    @ViewBuilder private func item(_ name: String, _ path: String, _ place: CGPoint) -> some View {
        var frame = CGRect(x: 0, y: 0, width: DiskImageArt.iconSize * 2, height: DiskImageArt.iconSize * 2)
        if let icon = NSWorkspace.shared.icon(forFile: URL(filePath: path).path).cgImage(forProposedRect: &frame, context: nil, hints: nil) {
            Image(decorative: icon, scale: 2).resizable().frame(width: DiskImageArt.iconSize, height: DiskImageArt.iconSize).position(place)
        }
        // Measured in a real window.
        Text(name).font(.system(size: DiskImageArt.textSize)).foregroundStyle(.black).position(x: place.x, y: place.y + DiskImageArt.iconSize / 2 + 18.5)
    }
}

/// In both sizes, for `tiffutil -cathidpicheck`, and once with the icons.
func saveDiskImage() throws {
    func draw(_ view: some View, _ scale: CGFloat, _ name: String) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        if let image = renderer.cgImage { try save(image, name) }
    }
    try draw(DiskImageArt(), 1, "disk-image")
    try draw(DiskImageArt(), 2, "disk-image@2x")
    try draw(DiskPreview(), 2, "disk-preview")
}

import SwiftUI

// The colors and the view of the app icon. What they are for is in
// .claude/skills/picture-style/SKILL.md.

extension Color {
    init(_ hex: Int, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: opacity)
    }

    static let plateTop = Color(0x45A6FF)
    static let plateBottom = Color(0x0A5CF5)
    /// The inside of the Mac.
    static let hollow = Color(0x0B49C4)
    static let shade = Color(0x0033A0, 0.35)
}

func across(_ stops: (Color, CGFloat)...) -> LinearGradient {
    LinearGradient(stops: stops.map { .init(color: $0.0, location: $0.1) }, startPoint: .leading, endPoint: .trailing)
}

func down(_ top: Color, _ bottom: Color) -> LinearGradient { LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom) }

/// Looks down at the ground from a corner. On the ground, x goes to the right
/// and z to the left, both towards the viewer.
struct Eye {
    var scale: CGFloat
    var center: CGPoint
    private let across = cos(CGFloat.pi / 4)
    private let down = cos(CGFloat.pi / 4) * sin(CGFloat.pi / 5)
    private let up = cos(CGFloat.pi / 5)

    init(scale: CGFloat, center: CGPoint) { (self.scale, self.center) = (scale, center) }

    func point(x: CGFloat, z: CGFloat, height: CGFloat) -> CGPoint {
        CGPoint(x: center.x + scale * across * (x - z), y: center.y + scale * down * (x + z) - height * scale * up)
    }

    /// A square with round corners that lies at a height.
    func square(_ side: CGFloat, _ radius: CGFloat, x: CGFloat = 0, z: CGFloat = 0, height: CGFloat) -> CGPath {
        let flat = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: CGRect(x: x - side / 2, y: z - side / 2, width: side, height: side)).cgPath
        var view = CGAffineTransform(a: scale * across, b: scale * down, c: -scale * across, d: scale * down, tx: center.x, ty: center.y - height * scale * up)
        return flat.copy(using: &view)!
    }

    /// The outline of a block that stands between two heights.
    func block(_ side: CGFloat, _ radius: CGFloat, x: CGFloat = 0, z: CGFloat = 0, from low: CGFloat, to high: CGFloat) -> CGPath {
        let (top, bottom) = (square(side, radius, x: x, z: z, height: high), square(side, radius, x: x, z: z, height: low))
        let (upper, lower) = (top.boundingBoxOfPath, bottom.boundingBoxOfPath)
        return top.union(bottom).union(CGPath(rect: CGRect(x: upper.minX, y: upper.midY, width: upper.width, height: lower.midY - upper.midY), transform: nil))
    }

    /// Something on the wall that faces left, `x` from its middle.
    func onFront(_ size: CGSize, x: CGFloat, height: CGFloat) -> CGPath {
        let round = min(size.width, size.height) / 2
        let flat = CGPath(roundedRect: CGRect(x: x - size.width / 2, y: -size.height / 2, width: size.width, height: size.height), cornerWidth: round, cornerHeight: round, transform: nil)
        var view = CGAffineTransform(a: scale * across, b: scale * down, c: 0, d: scale * up, tx: center.x - scale * across, ty: center.y + scale * down - height * scale * up)
        return flat.copy(using: &view)!
    }
}

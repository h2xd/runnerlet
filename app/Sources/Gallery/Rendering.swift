import AppKit
import Metal
import QuartzCore
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

// Draws views without a screen.

/// Draws a view with its glass, without a screen: this also works while the
/// display sleeps. A whole window comes out empty, but its parts do not. The
/// glass takes its color from what is behind the view.
func render(_ view: NSView, on background: CGColor, over behind: CGImage?, scale: CGFloat) -> CGImage? {
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let layer = view.layer else { return nil }
    let (width, height) = (Int(view.bounds.width * scale), Int(view.bounds.height * scale))
    let form = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    form.usage = [.renderTarget, .shaderRead]
    form.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: form) else { return nil }

    let root = CALayer()
    root.frame = CGRect(x: 0, y: 0, width: width, height: height)
    root.backgroundColor = background
    root.contents = behind
    layer.removeFromSuperlayer()
    root.addSublayer(layer)
    layer.anchorPoint = .zero
    layer.position = .zero
    layer.transform = CATransform3DMakeScale(scale, scale, 1)
    let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
    renderer.layer = root
    renderer.bounds = root.frame
    CATransaction.flush()
    renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
    renderer.addUpdate(renderer.bounds)
    renderer.render()
    renderer.endFrame()
    let last = queue.makeCommandBuffer()
    last?.commit()
    last?.waitUntilCompleted()

    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    // The renderer starts at the bottom, the bitmap at the top.
    let row = width * 4
    var upright = Data(capacity: bytes.count)
    for y in (0..<height).reversed() { upright.append(contentsOf: bytes[y * row..<(y + 1) * row]) }
    let order = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let source = CGDataProvider(data: upright as CFData), let colors = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: colors,
        bitmapInfo: order, provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
}

extension NSView {
    var firstList: NSTableView? { self as? NSTableView ?? subviews.lazy.compactMap(\.firstList).first }

    func hideScrollBars() {
        (self as? NSScroller)?.isHidden = true
        subviews.forEach { $0.hideScrollBars() }
    }
}

func save(_ image: CGImage, _ name: String) throws {
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        .write(to: folder.appending(path: "\(name).png"))
    print(name)
}

/// A page must never change the size of its window, nor be larger than it.
struct WrongSize: Error {
    var name: String
    var size: CGSize
}

/// The sidebar and the page together, when they do not fit into their window.
func tooLarge(_ view: NSView, _ size: CGSize) -> NSView? {
    if view is NSSplitView, view.frame.width > size.width || view.frame.height > size.height { return view }
    return view.subviews.lazy.compactMap { tooLarge($0, size) }.first
}

func draw(_ name: String, _ look: NSAppearance.Name, _ size: CGSize, _ make: () -> NSWindow, ready: (NSWindow) -> Void = { _ in }) async throws -> NSImage {
    let window = make()
    window.appearance = NSAppearance(named: look)
    window.setFrameOrigin(NSPoint(x: 40, y: 40))
    window.orderFrontRegardless()
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: app)
    defer { window.close() }
    guard let frame = window.contentView?.superview else { return NSImage(size: size) }
    frame.wantsLayer = true
    for round in 0..<6 {
        try await Task.sleep(for: .seconds(0.25))
        if round == 2 { ready(window) }
        frame.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }
    guard window.frame.size == size else { throw WrongSize(name: name, size: window.frame.size) }
    if let view = tooLarge(frame, size) { throw WrongSize(name: name, size: view.frame.size) }
    // The window itself draws its background, not one of the views.
    var background: CGColor?
    window.effectiveAppearance.performAsCurrentDrawingAppearance { background = window.backgroundColor.cgColor }
    let scale: CGFloat = 2
    guard let background, let colors = CGColorSpace(name: CGColorSpace.sRGB), let canvas = CGContext(
        data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
        space: colors, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return NSImage(size: size) }
    for part in frame.subviews {
        let place = part.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
        let behind = canvas.makeImage()?.cropping(to: CGRect(x: place.minX, y: CGFloat(canvas.height) - place.maxY, width: place.width, height: place.height))
        if let drawn = render(part, on: background, over: behind, scale: scale) { canvas.draw(drawn, in: place) }
    }
    return canvas.makeImage().map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
}

/// One picture with the dark look on the left and the light one on the right.
func pair(_ name: String, size: CGSize, _ make: () -> NSWindow) async throws {
    let (dark, light) = (try await draw(name, .darkAqua, size, make), try await draw(name, .aqua, size, make))
    let sheet = NSImage(size: NSSize(width: size.width * 2, height: size.height), flipped: false) { _ in
        dark.draw(in: NSRect(origin: .zero, size: size))
        light.draw(in: NSRect(origin: CGPoint(x: size.width, y: 0), size: size))
        return true
    }
    try saveSharp(sheet, name)
}

func saveSharp(_ image: NSImage, _ name: String, scale: CGFloat = 2) throws {
    if let image = sharp(image, scale: scale) { try save(image, name) }
}

func sharp(_ image: NSImage, scale: CGFloat = 2) -> CGImage? {
    image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
}

/// Every size of the icon, for `iconutil -c icns`, and the two for the iPhone.
func saveIcon() throws {
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: AppIconArt(isSmall: points <= 32))
            renderer.scale = CGFloat(points * scale) / 1024
            if let image = renderer.cgImage { try save(image, "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "")") }
        }
    }
    for (pixels, name) in [(180, "icon"), (512, "icon-512")] {
        let renderer = ImageRenderer(content: PhoneIconArt())
        renderer.scale = CGFloat(pixels) / 824
        renderer.isOpaque = true
        if let image = renderer.cgImage { try save(image, name) }
    }
}

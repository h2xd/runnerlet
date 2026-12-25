import AppKit
import RunnerKit
import RunnerWire

/// Draws the menu bar item. Everything is placed on whole pixels, so the
/// small bars stay sharp.
struct MenuBarImage {
    let layout: MenuBarLayout
    /// Without them, macOS draws it in black or white like its neighbors.
    let inks: Inks?

    private static let height: CGFloat = 18
    private static let barWidth: CGFloat = 5
    private static let gap: CGFloat = 2
    private static let groupGap: CGFloat = 8
    /// Between a symbol and its value. The tip of the job symbol needs more to look the same.
    private static let (jobGap, gaugeGap): (CGFloat, CGFloat) = (3, 2)

    var image: NSImage {
        let groups = layout.groups.map { ($0, groupWidth($0)) }
        let width = groups.map(\.1).reduce(0, +) + Self.groupGap * CGFloat(max(groups.count - 1, 0))
        let image = NSImage(size: NSSize(width: width, height: Self.height), flipped: false) { _ in
            var x: CGFloat = 0
            for (group, width) in groups {
                draw(group, in: NSRect(x: x, y: 0, width: width, height: Self.height))
                x += width + Self.groupGap
            }
            return true
        }
        image.isTemplate = inks == nil
        image.accessibilityDescription = layout.words
        return image
    }

    // MARK: Groups

    private func name(_ group: MenuBarLayout.Group) -> Lettering? {
        group.name.map { Lettering($0, .name, ink(nil, 0.9)) }
    }

    private func groupWidth(_ group: MenuBarLayout.Group) -> CGFloat {
        max(partsWidth(group), ceil(name(group)?.width ?? 0))
    }

    private func partsWidth(_ group: MenuBarLayout.Group) -> CGFloat {
        let small = group.name != nil
        return group.parts.map { width($0, small) }.reduce(0, +) + Self.gap * CGFloat(group.parts.count - 1)
    }

    private func draw(_ group: MenuBarLayout.Group, in box: NSRect) {
        NSGraphicsContext.current?.cgContext.setAlpha(group.dim ? 0.45 : 1)
        var content = NSRect(x: box.minX, y: 2, width: box.width, height: 14)
        if let name = name(group) {
            name.draw(at: NSPoint(x: box.midX - name.width / 2, y: 11.5))
            content = NSRect(x: box.minX, y: 0, width: box.width, height: 10)
        }
        var x = (content.midX - partsWidth(group) / 2).pixel
        for part in group.parts {
            let width = width(part, group.name != nil)
            draw(part, in: NSRect(x: x, y: content.minY, width: width, height: content.height), small: group.name != nil)
            x += width + Self.gap
        }
        NSGraphicsContext.current?.cgContext.setAlpha(1)
    }

    // MARK: Parts

    private func width(_ part: MenuBarLayout.Part, _ small: Bool) -> CGFloat {
        switch part {
        case .slots, .bar: Self.barWidth
        case .number(let n): ceil(symbol(Icon.job.symbol, small).size.width + Self.jobGap + value("\(n)", small).width) + 1
        case .percent(let gauge, let n):
            ceil(symbol(gauge.symbol, small).size.width + Self.gaugeGap + value(n.map { "\($0)%" } ?? "–", small).width) + 1
        case .result(let result): ceil(symbol(result.mark, small, weight: .heavy).size.width)
        case .icon: ceil(symbol(Icon.mac.symbol, small).size.width)
        case .paused: ceil(symbol(Icon.pause.symbol, small).size.width)
        case .toDo: ceil(symbol("exclamationmark.circle.fill", small).size.width)
        }
    }

    private func draw(_ part: MenuBarLayout.Part, in box: NSRect, small: Bool) {
        switch part {
        case .slots(let busy, let slots):
            let gap: CGFloat = small ? 1 : 1.5
            let height = ((box.height - gap * CGFloat(slots - 1)) / CGFloat(slots)).pixelDown
            for slot in 0..<slots {
                let block = NSRect(x: box.minX, y: box.minY + CGFloat(slot) * (height + gap), width: box.width, height: height)
                fill(block, slot < busy ? ink(\.running) : ink(nil, 0.28))
            }
        case .bar(let gauge, let back, let front):
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: box, xRadius: 1.5, yRadius: 1.5).addClip()
            let color = gauge.ink
            fill(level(MenuBarLayout.barSteps, box), ink(nil, 0.28), radius: 0)
            fill(level(back, box), ink(color, 0.45), radius: 0)
            fill(level(front, box), ink(color), radius: 0)
            NSGraphicsContext.restoreGraphicsState()
        case .number(let n):
            label(symbol(Icon.job.symbol, small, tint: n > 0 ? \.running : nil), Self.jobGap, "\(n)", in: box, small)
        case .percent(let gauge, let n):
            label(symbol(gauge.symbol, small, tint: gauge.ink), Self.gaugeGap, n.map { "\($0)%" } ?? "–", in: box, small)
        case .result(let result): draw(symbol(result.mark, small, tint: result.ink, weight: .heavy), in: box)
        case .icon: draw(symbol(Icon.mac.symbol, small), in: box)
        case .paused: draw(symbol(Icon.pause.symbol, small, tint: \.attention), in: box)
        case .toDo: draw(symbol("exclamationmark.circle.fill", small, tint: \.attention), in: box)
        }
    }

    private func draw(_ icon: NSImage, in box: NSRect) {
        icon.draw(in: NSRect(x: box.minX, y: (box.midY - icon.size.height / 2).pixel, width: icon.size.width, height: icon.size.height))
    }

    private func level(_ steps: Int, _ box: NSRect) -> NSRect {
        let height = (box.height * CGFloat(steps) / CGFloat(MenuBarLayout.barSteps)).pixel
        return NSRect(x: box.minX, y: box.minY, width: box.width, height: steps == 0 ? 0 : max(height, 1))
    }

    private func label(_ icon: NSImage, _ gap: CGFloat, _ words: String, in box: NSRect, _ small: Bool) {
        icon.draw(in: NSRect(x: box.minX, y: (box.midY - icon.size.height / 2).pixel, width: icon.size.width, height: icon.size.height),
                  from: .zero, operation: .sourceOver, fraction: inks == nil ? 0.75 : 1)
        let value = value(words, small)
        value.draw(at: NSPoint(x: box.minX + icon.size.width + gap, y: box.midY - value.height / 2))
    }

    // MARK: Ink

    /// No meaning is the color of text.
    private func ink(_ meaning: KeyPath<Inks, NSColor>?, _ alpha: CGFloat = 1) -> NSColor {
        let color = inks.map { inks in meaning.map { inks[keyPath: $0] } ?? .labelColor }
        return (color ?? .black).withAlphaComponent(alpha)
    }

    private func fill(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 1.25) {
        guard rect.height > 0 else { return }
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private func value(_ words: String, _ small: Bool) -> Lettering {
        Lettering(words, small ? .smallValue : .value, ink(nil))
    }

    private func symbol(_ name: String, _ small: Bool, tint: KeyPath<Inks, NSColor>? = nil, weight: NSFont.Weight = .medium) -> NSImage {
        let look = NSImage.SymbolConfiguration(pointSize: small ? 7 : 11, weight: weight)
            .applying(.init(paletteColors: [ink(tint)]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) ?? NSImage()
    }
}

private extension JobResult? {
    /// Each result has a shape of its own, because the item has no colors
    /// unless the user wants them.
    var mark: String {
        switch self {
        case .running: "play.fill"
        case .success: "checkmark"
        case .failure: "xmark"
        case .stopped: "stop.fill"
        case .skipped, .unknown, nil: "minus"
        }
    }

    var ink: KeyPath<Inks, NSColor>? {
        switch self {
        case .running: \.running
        case .success: \.passed
        case .failure: \.failed
        case .stopped, .skipped, .unknown, nil: nil
        }
    }
}

private extension MenuBarLayout.Gauge {
    var ink: KeyPath<Inks, NSColor> { self == .cpu ? \.cpu : \.memory }
}

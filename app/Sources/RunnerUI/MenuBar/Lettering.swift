import AppKit
import CoreText

/// Words in the letters of the menu bar item. Each letter starts on a whole
/// pixel and its upright strokes are whole pixels wide, so small words are sharp.
struct Lettering {
    /// Where the last letter ends. The first one begins at 0.
    let width: CGFloat
    let height: CGFloat
    private let letters: [(line: CTLine, x: CGFloat)]

    /// All digits take the same room, so the item does not move while a number changes.
    init(_ words: String, _ face: Face, _ color: NSColor = .black) {
        var (letters, width, pen): ([(line: CTLine, x: CGFloat)], CGFloat, CGFloat) = ([], 0, 0)
        for character in words {
            let letter = Letter(character, face.font, color)
            let room = character.isNumber ? face.digitWidth : letter.width
            var start: CGFloat = 0
            if !letters.isEmpty {
                let gap = face.gap ?? pen - width + letter.ink.minX + 0.2
                start = width + max(gap.pixel, 0.5)
            }
            let x = start + (room - letter.ink.width).rounded() / 2 - letter.ink.minX
            letters.append((letter.line, x))
            (width, pen) = (start + room, x + letter.advance)
        }
        (self.letters, self.width, height) = (letters, width, face.font.capHeight)
    }

    func draw(at start: CGPoint) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for letter in letters {
            context.textPosition = CGPoint(x: start.x.pixel + letter.x, y: start.y.pixel)
            CTLineDraw(letter.line, context)
        }
    }
}

extension Lettering {
    /// Anybody in one size. Its weight makes the strokes 1 or 1.25 points wide.
    struct Face {
        let font: NSFont
        /// Between two letters. Nil leaves it to the font.
        let gap: CGFloat?
        let digitWidth: CGFloat

        /// Above the meters.
        static let name = Face(capitals: 5, weight: 600, gap: nil)
        /// Next to a symbol.
        static let value = Face(capitals: 8, weight: 443, gap: 1)
        /// Next to a symbol, below a name.
        static let smallValue = Face(capitals: 6.5, weight: 440, gap: 0.5)

        private static let file = CTFontManagerCreateFontDescriptorFromData(Data(PackageResources.MenuBarLetters_ttf) as CFData)!

        private init(capitals: CGFloat, weight: CGFloat, gap: CGFloat?) {
            let wght = 0x7767_6874
            let weighted = CTFontDescriptorCreateCopyWithVariation(Self.file, wght as CFNumber, weight)
            let size = capitals / CTFontGetCapHeight(CTFontCreateWithFontDescriptor(weighted, 1, nil))
            let font = CTFontCreateWithFontDescriptor(weighted, size, nil) as NSFont
            (self.font, self.gap) = (font, gap)
            digitWidth = "0123456789".map { Letter($0, font, .black).width }.max() ?? 0
        }
    }

    private struct Letter {
        let line: CTLine
        let ink: CGRect
        let advance: CGFloat

        init(_ character: Character, _ font: NSFont, _ color: NSColor) {
            line = CTLineCreateWithAttributedString(NSAttributedString(string: String(character), attributes: [.font: font, .foregroundColor: color]))
            ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            advance = CTLineGetTypographicBounds(line, nil, nil, nil)
        }

        /// In whole pixels. A round letter may be a little wider.
        var width: CGFloat { (ink.width - 0.1).pixelUp }
    }
}

extension CGFloat {
    var pixel: CGFloat { (self * 2).rounded() / 2 }
    var pixelDown: CGFloat { (self * 2).rounded(.down) / 2 }
    var pixelUp: CGFloat { (self * 2).rounded(.up) / 2 }
}

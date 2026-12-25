import CoreText
@testable import RunnerUI
import SwiftUI

// The look of the README pictures. How to use it is in
// .claude/skills/picture-style/SKILL.md.

/// The two fonts of the pictures, those of the website. They are not in the app.
enum Face: String {
    /// For titles: wide and round like the Mac of the icon.
    case title = "Unbounded"
    /// For everything else.
    case text = "Onest"

    func callAsFunction(_ size: CGFloat, _ weight: CGFloat) -> Font {
        let file = URL(filePath: "www/src/fonts/\(rawValue).woff2") as CFURL
        guard let font = (CTFontManagerCreateFontDescriptorsFromURL(file) as? [CTFontDescriptor])?.first else { fatalError("no \(file)") }
        // The four letters of the axis "wght", as a number.
        let changes = [kCTFontVariationAttribute: [0x7767_6874: weight]] as CFDictionary
        return Font(CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(font, changes), size, nil))
    }
}

/// The plate of the icon behind a whole picture.
struct Backdrop: View {
    /// Glass turns turquoise on the full blue, so it gets a pale one.
    var isPale = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch (scheme, isPale) {
        case (.dark, _): down(Color(0x1A5FD0), Color(0x07287F))
        case (_, true): down(Color(0xCFE5FF), Color(0x6FA8FF))
        default: down(.plateTop, .plateBottom)
        }
    }
}

/// A white card on the plate, with the shadow of the icon. Dark, it is a deep blue.
struct Card: ViewModifier {
    var corner: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let isDark = scheme == .dark
        content.background {
            shape.fill(isDark ? down(Color(0x0A2E7C), Color(0x071F5C)) : down(.white, Color(0xEAF3FF)))
                .strokeBorder(.white.opacity(isDark ? 0.16 : 0.9), lineWidth: 1)
                .shadow(color: Color(0x00226E, isDark ? 0.4 : 0.3), radius: 12, y: 7)
        }
    }
}

extension View {
    func card(_ corner: CGFloat) -> some View { modifier(Card(corner: corner)) }
}

/// The top of the README: the icon grown wide, with a job that arrives.
struct Header: View {
    static let size = CGSize(width: 1280, height: 400)

    var body: some View {
        ZStack {
            Backdrop()
            MacWithJobs(scale: 142, arriving: 0.34).position(x: 286, y: 210)
            VStack(alignment: .leading, spacing: 20) {
                Text("Runnerlet").font(Face.title(80, 700)).tracking(-0.8)
                Text("A GitHub Actions runner for your Mac.\nEvery job gets a fresh, small Linux VM.")
                    .font(Face.text(31, 480)).lineSpacing(6)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 540)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(.rect(cornerRadius: corner(Self.size.width), style: .continuous))
    }
}

/// What a chat shows for a link to the website, often as small as a stamp.
struct Share: View {
    static let size = CGSize(width: 1200, height: 630)

    var body: some View {
        ZStack {
            Backdrop()
            MacWithJobs(scale: 196, arriving: 0.34).position(x: 898, y: 334)
            VStack(alignment: .leading, spacing: 26) {
                Text("Runnerlet").font(Face.title(86, 700)).tracking(-0.9)
                Text("A GitHub Actions runner\nfor your Mac.").font(Face.text(42, 500)).lineSpacing(6)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 76)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

func saveShare() throws {
    let renderer = ImageRenderer(content: Share())
    if let image = renderer.cgImage { try save(image, "share") }
}

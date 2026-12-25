/// How the user sees colors. Every mode keeps the same meanings apart for the
/// eyes that it is made for.
public enum ColorMode: String, Codable, CaseIterable, Sendable {
    /// Green and red, as macOS has them.
    case standard
    /// For eyes that see little red or green (protanopia, deuteranopia).
    case redGreen
    /// For eyes that see little blue or yellow (tritanopia).
    case blueYellow
    /// Only shades of gray.
    case gray
}

/// The colors with a meaning. `PaletteTests` computes how far apart they are
/// for each kind of color blindness, so change them together with it.
public struct Palette: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        /// The colors of macOS.
        case blue, green, red
        case mixed(light: UInt32, dark: UInt32)
    }

    public var running = Tone.blue
    public var passed = Tone.green
    public var failed = Tone.red
    /// A step darker than the orange of macOS, which is too pale for white signs.
    public var attention = Tone.mixed(light: 0xE8700A, dark: 0xF07C14)
    public var cpu = Tone.mixed(light: 0x0A93A6, dark: 0x17A2B0)
    public var memory = Tone.mixed(light: 0x7A5AE0, dark: 0x9A7BF5)
    /// For a sign on top of one of the others.
    public var sign = Tone.mixed(light: 0xFFFFFF, dark: 0xFFFFFF)

    public init(_ mode: ColorMode) {
        switch mode {
        case .standard: break
        case .redGreen:
            passed = .mixed(light: 0x0055C8, dark: 0x66B3FF)
            failed = .mixed(light: 0xB04400, dark: 0xD0621A)
            attention = .mixed(light: 0xC08A1A, dark: 0xDCA02A)
        case .blueYellow:
            running = .mixed(light: 0x2F4FD6, dark: 0x5B7CFF)
            passed = .mixed(light: 0x0C8A8F, dark: 0x2FC4BD)
            failed = .mixed(light: 0xC0103E, dark: 0xE0244F)
            attention = .mixed(light: 0xDE7C00, dark: 0xDC9A24)
        case .gray:
            running = .mixed(light: 0x48484A, dark: 0xC7C7CC)
            passed = .mixed(light: 0x86868B, dark: 0x8E8E93)
            failed = .mixed(light: 0x1D1D1F, dark: 0xF5F5F7)
            attention = .mixed(light: 0x3A3A3C, dark: 0xD1D1D6)
            (cpu, memory) = (attention, passed)
            sign = .mixed(light: 0xFFFFFF, dark: 0x1C1C1E)
        }
    }
}

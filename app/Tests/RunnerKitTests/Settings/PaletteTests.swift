import Foundation
import Testing

@testable import RunnerKit

/// What an eye makes of a color. The matrices are those of Machado, Oliveira
/// and Fernandes (2009) for eyes that lack one kind of cone.
private enum Eye: CaseIterable {
    case full, protan, deutan, tritan

    private var matrix: [[Double]] {
        switch self {
        case .full: [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        case .protan: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
        case .deutan: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
        case .tritan: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]
        }
    }

    func sees(_ light: [Double]) -> [Double] {
        matrix.map { row in min(max(zip(row, light).map { $0 * $1 }.reduce(0, +), 0), 1) }
    }

    /// How different two colors look, in OKLab. Below 10 they are easy to mix up.
    func distance(_ one: UInt32, _ other: UInt32) -> Double {
        let (a, b) = (lab(sees(linear(one))), lab(sees(linear(other))))
        return 100 * zip(a, b).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }
}

private func linear(_ color: UInt32) -> [Double] {
    [16, 8, 0].map { shift in
        let part = Double(color >> shift & 0xFF) / 255
        return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
    }
}

private func lab(_ c: [Double]) -> [Double] {
    let l = cbrt(0.4122214708 * c[0] + 0.5363325363 * c[1] + 0.0514459929 * c[2])
    let m = cbrt(0.2119034982 * c[0] + 0.6806995451 * c[1] + 0.1073969566 * c[2])
    let s = cbrt(0.0883024619 * c[0] + 0.2817188376 * c[1] + 0.6299787005 * c[2])
    return [
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    ]
}

private func contrast(_ one: UInt32, _ other: UInt32) -> Double {
    let lights = [one, other].map { color in zip([0.2126, 0.7152, 0.0722], linear(color)).map { $0 * $1 }.reduce(0, +) }.sorted()
    return (lights[1] + 0.05) / (lights[0] + 0.05)
}

private extension Palette.Tone {
    /// The colors of macOS 26 are only here for the comparison.
    func color(isDark: Bool) -> UInt32 {
        switch self {
        case .blue: isDark ? 0x0091FF : 0x0088FF
        case .green: isDark ? 0x30D158 : 0x34C759
        case .red: isDark ? 0xFF4245 : 0xFF383C
        case .mixed(let light, let dark): isDark ? dark : light
        }
    }
}

@Suite struct PaletteTests {
    private static let eyes: [ColorMode: [Eye]] = [
        .standard: [.full], .redGreen: [.full, .protan, .deutan], .blueYellow: [.full, .tritan], .gray: Eye.allCases,
    ]

    @Test(arguments: ColorMode.allCases, [false, true])
    func theEyesOfAModeTellItsColorsApart(mode: ColorMode, isDark: Bool) throws {
        let palette = Palette(mode)
        let far: [(KeyPath<Palette, Palette.Tone>, KeyPath<Palette, Palette.Tone>, Double)] = [
            (\.passed, \.failed, 25), (\.passed, \.attention, 20), (\.cpu, \.memory, 10),
        ]
        for eye in try #require(Self.eyes[mode]) {
            for (one, other, least) in far {
                let distance = eye.distance(palette[keyPath: one].color(isDark: isDark), palette[keyPath: other].color(isDark: isDark))
                #expect(distance >= least, "\(one) and \(other) for the \(eye) eye: \(distance)")
            }
        }
    }

    /// The reason for the modes.
    @Test func greenAndRedAreNearlyTheSameForManyEyes() {
        let (green, red) = (Palette.Tone.green.color(isDark: false), Palette.Tone.red.color(isDark: false))
        #expect(Eye.full.distance(green, red) > 35 && Eye.deutan.distance(green, red) < 8)
    }

    /// Three to one is what WCAG asks of signs. macOS itself is below that
    /// with its green, which is why the standard mode is not in here.
    @Test(arguments: [ColorMode.redGreen, .blueYellow, .gray], [false, true])
    func everyColorStandsOutFromThePage(mode: ColorMode, isDark: Bool) {
        let palette = Palette(mode)
        for tone in [\Palette.running, \.passed, \.failed, \.attention, \.cpu, \.memory] {
            let color = palette[keyPath: tone].color(isDark: isDark)
            #expect(contrast(color, isDark ? 0x1E1E1E : 0xFFFFFF) >= 2.99, "\(tone)")
            #expect(contrast(color, palette.sign.color(isDark: isDark)) >= 2, "a sign on \(tone)")
        }
    }
}

import AppKit
import Testing
@testable import RunnerUI

@MainActor @Suite struct LetteringTests {
    /// Otherwise the whole menu bar moves with every reading.
    @Test func numbersWithTheSameDigitsAreEquallyWide() {
        for face in [Lettering.Face.value, .smallValue] {
            #expect(Set((0...9).map { Lettering("\($0)%", face).width }).count == 1)
            #expect(Set((10...99).map { Lettering("\($0)%", face).width }).count == 1)
        }
    }

    @Test func everyWidthIsInWholePixels() {
        for words in ["MINI", "STUD", "GEWÜ", "R2D2", "ЖУК", "日本", "62%", "100%", "–"] {
            for face in [Lettering.Face.name, .value, .smallValue] {
                let width = Lettering(words, face).width
                #expect(width > 0 && width == width.pixel, "\(words)")
            }
        }
    }

    @Test func theFontIsTheOneInTheApp() {
        #expect(Lettering.Face.name.font.familyName?.hasPrefix("Anybody") == true)
        #expect(abs(Lettering.Face.name.font.capHeight - 5) < 0.01)
        #expect(Lettering.Face.name.font != Lettering.Face.value.font)
    }
}

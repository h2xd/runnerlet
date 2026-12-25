import RunnerKit
import RunnerWire
import SwiftUI

/// The color modes next to each other, each in its own colors.
struct ColorModePicker: View {
    @Binding var mode: ColorMode

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ForEach(ColorMode.allCases, id: \.self) { mode in
                    let isChosen = mode == self.mode
                    Button { withAnimation(.snappy) { self.mode = mode } } label: { Swatch(mode: mode, isChosen: isChosen) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mode.title).accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
            Text(mode.words).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
        }
        .padding(.vertical, 4)
    }
}

/// A week of jobs and the signs, as this mode shows them.
private struct Swatch: View {
    var mode: ColorMode
    var isChosen: Bool
    private static let days: [(passed: CGFloat, failed: CGFloat)] = [(14, 0), (20, 0), (12, 7), (24, 0), (17, 0), (13, 9), (21, 0)]

    var body: some View {
        let inks = Inks(mode)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Self.days.indices, id: \.self) { index in
                    let day = Self.days[index]
                    VStack(spacing: 1.5) {
                        if day.failed > 0 {
                            StripPart(color: Color(nsColor: inks.failed), isMarked: mode.marksFailures, stripes: Color(nsColor: inks.sign))
                                .frame(height: day.failed)
                        }
                        StripPart(color: Color(nsColor: inks.passed)).frame(height: day.passed)
                    }
                    .frame(width: 8)
                }
            }
            .frame(height: 26, alignment: .bottom)
            HStack(spacing: 5) {
                sign(JobResult.success.symbol, inks.passed)
                sign(JobResult.failure.symbol, inks.failed)
                sign("exclamationmark.circle.fill", inks.attention)
                sign("play.circle.fill", inks.running)
            }
            Text(mode.title).font(.system(size: 11, weight: isChosen ? .semibold : .regular)).lineLimit(1)
        }
        .padding(.vertical, 12).frame(maxWidth: .infinity)
        .background(Color.card, in: shape)
        .overlay { shape.strokeBorder(isChosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.hairline), lineWidth: isChosen ? 2 : 1) }
        .contentShape(shape)
    }

    private func sign(_ symbol: String, _ ink: NSColor) -> some View {
        Image(systemName: symbol).symbolRenderingMode(.hierarchical).font(.system(size: 13)).foregroundStyle(Color(nsColor: ink))
    }
}

extension ColorMode {
    var title: String {
        switch self {
        case .standard: "Standard"
        case .redGreen: "Blue and Orange"
        case .blueYellow: "Teal and Red"
        case .gray: "Gray"
        }
    }

    var words: String {
        switch self {
        case .standard: "Passed is green, and failed is red."
        case .redGreen: "When red and green look alike (protanopia, deuteranopia). Failed jobs also have stripes."
        case .blueYellow: "When blue and yellow look alike (tritanopia). Failed jobs also have stripes."
        case .gray: "Without any color. Failed is the strongest shade and has stripes."
        }
    }

    /// Whether failed jobs have stripes as well as a color.
    var marksFailures: Bool { self != .standard }
}

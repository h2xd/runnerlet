import FilmStudio
import SwiftUI

extension Film {
    /// The whole page. The pointer changes it, and nothing else moves.
    var limits: some View {
        let start = Start.limits, come = glide(part(t, start + 0.05, 1.5)), size = FilmScreen.limits, zoom: CGFloat = 1.25
        let (jobs, advanced, field, enter, hint) = (beat(Beat.moreJobs), beat(Beat.advanced), beat(Beat.field), beat(Beat.enter), beat(Beat.hint))
        let legs = [Leg(start + 1.3, 1.3, jobsPlace), Leg(start + 4.0, 1.05, advancedPlace), Leg(start + 5.95, 0.85, memoryPlace), Leg(start + 8.95, 1.25, hintPlace)]
        let open = smooth(part(t, advanced + 0.05, 0.75))
        let memory = 8 * smooth(part(t, enter, 1.0)) + 16 * smooth(part(t, hint + 0.05, 1.5))
        return ZStack {
            side("You set\nhow much\nit may use.", start + 0.3, until: start + 4.2)
            side("Or type\nexact\nnumbers.", start + 4.3, until: start + 9.0)
            side("After 50 jobs,\nit suggests\nbetter limits.", start + 9.1)
            ZStack(alignment: .topLeading) {
                if open < 1 {
                    layer("limits-2", size)
                    layer("limits-3", size).opacity(Double(smooth(part(t, jobs + 0.04, 0.4))))
                }
                if t > advanced {
                    exact(memory, size, hint: smooth(part(t, hint + 0.2, 0.7))).modifier(Unfold(open: open, size: size))
                    if open < 1 { layer("limits-3", size).mask(alignment: .top) { Rectangle().frame(height: Unfold.fold) }.opacity(1 - Double(open)) }
                }
                if t > field, t < enter + 1.05 { typing(field, enter).position(x: 644, y: 149) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
            .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white).shadow(color: Color(0x00226E, 0.42), radius: 24, y: 13) }
            .overlay { Pointer(t: t, from: CGPoint(x: 560, y: 850), legs: legs, clicks: [jobs, advanced, field, hint], zoom: zoom) }
            .scaleEffect(zoom)
            .position(x: 1300, y: 540 + 1050 * (1 - come))
        }
    }

    // Where the pointer clicks, on the page.
    private var jobsPlace: CGPoint { CGPoint(x: 740, y: 86) }
    private var advancedPlace: CGPoint { CGPoint(x: 734, y: 331) }
    private var memoryPlace: CGPoint { CGPoint(x: 617, y: 154) }
    private var hintPlace: CGPoint { CGPoint(x: 706, y: 705) }

    /// The page with exact fields, for any RAM between two pictures. Only the
    /// bars blend, so every number stays sharp.
    private func exact(_ step: CGFloat, _ size: CGSize, hint: CGFloat) -> some View {
        let steps = FilmScreen.memory, low = min(Int(step), steps.count - 1), more = step - CGFloat(low), row: CGFloat = 677.5
        return ZStack(alignment: .top) {
            layer("exact-\(steps[min(Int(step.rounded()), steps.count - 1)])", size)
            if more > 0, low + 1 < steps.count {
                ZStack {
                    layer("exact-\(steps[low])", size)
                    layer("exact-\(steps[low + 1])", size).opacity(Double(more))
                }
                .mask {
                    Path { path in
                        for (top, bottom) in [(262.0, 281.0), (587.0, 668.0)] { path.addRect(CGRect(x: 0, y: top, width: size.width, height: bottom - top)) }
                    }
                }
            }
            ZStack {
                layer("exact-\(steps[0])", size)
                layer("exact-\(steps.last!)", size).opacity(Double(hint))
            }
            .mask(alignment: .bottom) { Rectangle().frame(height: size.height - row) }
        }
    }

    /// The field for the RAM while a number is typed.
    private func typing(_ click: Double, _ enter: Double) -> some View {
        let typed = "3584", count = Beat.digits.count { t >= beat($0) }, focus = smooth(part(t, click, 0.2)) * (1 - smooth(part(t, enter, 0.3)))
        let text = count == 0 ? "4096" : String(typed.prefix(count)), isMarked = count == 0
        let blink = isMarked || t > enter ? 0 : 1.0
        return HStack(spacing: 1) {
            Text(text).font(.system(size: 13)).monospacedDigit().foregroundStyle(.black.opacity(0.85))
                .background { Rectangle().fill(Color(0xB3D7FF)).padding(.vertical, -1).opacity(isMarked ? Double(focus) : 0) }
            Rectangle().fill(.black).frame(width: 1, height: 16).opacity(blink).padding(.trailing, -2)
        }
        .frame(width: 66, height: 26, alignment: .trailing).padding(.horizontal, 8)
        .background(.white, in: .rect(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).inset(by: -1.5).stroke(Color(0x0A7AFF, 0.55 * Double(focus)), lineWidth: 3) }
    }
}

/// The page while the row below "Advanced" comes out. Everything below the row
/// is in one piece and goes down with it.
struct Unfold: ViewModifier {
    /// Where the card ends without the row, how high the row is, and where the
    /// sidebar ends.
    static let fold: CGFloat = 354, row: CGFloat = 115, side: CGFloat = 234
    var open: CGFloat
    var size: CGSize

    func body(content: Content) -> some View {
        if open == 1 {
            content
        } else {
            ZStack(alignment: .topLeading) {
                content
                Rectangle().fill(.white).frame(width: size.width - Self.side, height: size.height).offset(x: Self.side, y: Self.fold + Self.row * open)
                content.mask(alignment: .bottomTrailing) { Rectangle().frame(width: size.width - Self.side, height: size.height - Self.fold - Self.row) }
                    .offset(y: -Self.row * (1 - open))
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading).clipped()
        }
    }
}

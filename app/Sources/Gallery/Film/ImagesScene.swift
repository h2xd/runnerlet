import FilmStudio
import SwiftUI

extension Film {
    private static let choices: [(job: String, name: String, base: String)] = [
        ("test", "ubuntu", "ubuntu:24.04"), ("api", "go", "golang:1.26-bookworm"), ("web", "node", "node:24-bookworm"),
    ]

    var images: some View {
        let start = Start.images, come = glide(part(t, start + 0.05, 1.5))
        let sheet = CGRect(x: 170, y: 250, width: 800, height: 680), left: CGFloat = 1210
        return ZStack {
            title("Pick an image for each job.", start + 0.1)
            VStack(alignment: .leading, spacing: 0) {
                Label("ci.yml", systemImage: "doc.text").font(FilmType.name).frame(height: 70)
                Text("jobs:").frame(height: 62)
                ForEach(Array(Self.choices.enumerated()), id: \.offset) { place, choice in
                    let on = smooth(part(t, beat(Beat.images[place]) - 0.66, 0.5))
                    Text("  \(choice.job):").frame(height: 62)
                    HStack(spacing: 0) {
                        Text("    runs-on: ")
                        Text("mac-mini-\(choice.name)").foregroundStyle(on > 0.5 ? .white : Color.plateBottom)
                            .padding(.horizontal, 16).padding(.vertical, 5)
                            .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.plateBottom.opacity(0.12 + 0.88 * Double(on))) }
                    }
                    .frame(height: 62).padding(.bottom, place < 2 ? 18 : 0)
                }
            }
            .font(.system(size: 34, weight: .medium, design: .monospaced)).foregroundStyle(Color(0x0B1B3F))
            .padding(.leading, 56).frame(width: sheet.width, height: sheet.height, alignment: .leading)
            .card(44)
            .position(x: sheet.midX, y: sheet.midY + 1000 * (1 - come))
            ForEach(Array(Self.choices.enumerated()), id: \.offset) { place, choice in
                let begin = beat(Beat.images[place]) - 0.61, draw = smooth(part(t, begin, 0.7)), show = glide(part(t, begin + 0.35, 0.9))
                let from = CGPoint(x: sheet.maxX, y: 250 + 42 + 70 + 62 + 62 + 31 + 142 * CGFloat(place)), to = CGPoint(x: left - 26, y: 350 + 210 * CGFloat(place))
                link(from, to, draw)
                HStack(spacing: 18) {
                    JobAlone(scale: 160).offset(y: 40).frame(width: 176, height: 190)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(choice.name).font(Face.title(46, 650)).tracking(-0.6)
                        Text(choice.base).font(.system(size: 28, weight: .medium, design: .monospaced)).opacity(0.85)
                    }
                }
                .fixedSize().frame(width: 640, alignment: .leading)
                .scaleEffect(0.86 + 0.14 * show, anchor: .leading).opacity(Double(smooth(part(t, begin + 0.35, 0.5))))
                .position(x: left + 320, y: to.y)
            }
            words("Or any other image with Debian or Ubuntu.", FilmType.note, at: start + 2.7).frame(width: 640, alignment: .leading).position(x: left + 340, y: 910)
        }
    }

    private func link(_ from: CGPoint, _ to: CGPoint, _ draw: CGFloat) -> some View {
        let middle = (from.x + to.x) / 2
        return ZStack {
            Path { path in
                path.move(to: from)
                path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
            }
            .trim(from: 0, to: draw).stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            Circle().fill(.white).frame(width: 20, height: 20).scaleEffect(min(draw * 6, 1)).position(from)
            Circle().fill(.white).frame(width: 20, height: 20).scaleEffect(max(draw * 6 - 5, 0)).position(to)
        }
        .shadow(color: .shade, radius: 9, y: 5)
    }
}

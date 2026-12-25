import FilmStudio
import SwiftUI

extension Film {
    private static let facts: [(String, String, String)] = [
        ("key.fill", "Tokens in your keychain", "Closed to other apps"),
        ("shippingbox.fill", "A fresh VM each time", "Jobs never see your files"),
        ("dollarsign.circle.fill", "No GitHub-hosted minutes", "Your Mac does the work"),
        ("chevron.left.forwardslash.chevron.right", "Open source", "MIT license"),
    ]

    var points: some View {
        let start = Start.points
        return ZStack {
            title("Light, private and open.", start + 0.1)
            HStack(spacing: 32) {
            fact(start + 0.2) {
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "memorychip.fill").font(.system(size: 60, weight: .semibold))
                    Spacer()
                    Text("~20 MB").font(Face.title(116, 750)).tracking(-3).fixedSize()
                    Text("of RAM, for the engine and\nthe menu bar app together").font(FilmType.text).foregroundStyle(Color(0x0B1B3F, 0.75)).fixedSize().padding(.top, 14)
                }
                .foregroundStyle(Color.plateBottom).padding(52).frame(width: 720, height: 672, alignment: .leading)
            }
            Grid(horizontalSpacing: 32, verticalSpacing: 32) {
                ForEach(0..<2) { row in
                    GridRow {
                        ForEach(0..<2) { column in
                            let (symbol, title, note) = Self.facts[row * 2 + column]
                            fact(start + 0.45 + 0.22 * Double(row * 2 + column)) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Image(systemName: symbol).font(.system(size: 46, weight: .semibold)).foregroundStyle(Color.plateBottom).frame(height: 56)
                                    Spacer()
                                    Text(title).font(Face.title(30, 650)).tracking(-0.4).foregroundStyle(Color(0x0B1B3F)).fixedSize(horizontal: false, vertical: true)
                                    Text(note).font(FilmType.small).foregroundStyle(Color(0x0B1B3F, 0.7)).padding(.top, 10)
                                }
                                .padding(36).frame(width: 412, height: 320, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
            .position(x: 960, y: 610)
        }
    }

    private func fact(_ start: Double, @ViewBuilder _ content: () -> some View) -> some View {
        let come = glide(part(t, start, 1.3))
        return content().card(44).scaleEffect(0.95 + 0.05 * come).offset(y: 90 * (1 - come)).opacity(Double(smooth(part(t, start, 0.7))))
    }

    var ending: some View {
        let start = Start.end, come = glide(part(t, start + 0.05, 1.5))
        let bob = 0.34 + 0.05 * CGFloat(cos((t - start) * 2.2)) + 2.8 * (1 - glide(part(t, start + 0.5, 1.7))) + 3.7 * (1 - come)
        return ZStack {
            MacWithJobs(scale: 312, arriving: bob).compositingGroup().position(x: 560, y: 610 + 900 * (1 - come))
            VStack(alignment: .leading, spacing: 26) {
                words("Runnerlet", FilmType.huge, at: start + 0.4, tracking: -1)
                words("A GitHub Actions runner\nfor your Mac.", FilmType.text, at: start + 0.8).lineSpacing(8)
                let show = glide(part(t, start + 1.2, 1.0))
                Text(verbatim: "github.com/h2xd/runnerlet").font(FilmType.address).foregroundStyle(Color.plateBottom).fixedSize()
                    .padding(.horizontal, 36).frame(height: 88)
                    .background { Capsule().fill(.white).shadow(color: Color(0x00226E, 0.35), radius: 22, y: 12) }
                    .padding(.top, 22).scaleEffect(0.92 + 0.08 * show, anchor: .leading).opacity(Double(smooth(part(t, start + 1.2, 0.6))))
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 1010)
        }
    }
}

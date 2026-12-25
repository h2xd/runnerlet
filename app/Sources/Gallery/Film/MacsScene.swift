import FilmStudio
import SwiftUI

extension Film {
    private static let falls = Beat.landings.map { beat($0) - fallLength }

    var macs: some View {
        let come = glide(part(t, Start.mac, 1.5)), right = smooth(part(t, Start.mac + 3.2, 1.6)), pan = smooth(part(t, Start.both - 0.35, 1.6))
        let end = Start.both - 0.05, wave = Start.both + 1.35
        return ZStack {
            FilmMac(scale: 330, lifts: Self.falls.enumerated().map { place, start in fall(t, start).map { $0 + hop(t, wave + 0.09 * Double(place)) } })
                .offset(y: push(t, Self.falls))
                .scaleEffect(mix(1, 0.72, pan))
                .position(x: mix(mix(960, 1370, right), 540, pan), y: mix(620, 700, pan) + 900 * (1 - come))
            VStack(alignment: .leading, spacing: 30) {
                words("Your Mac\nhas room.", FilmType.big, at: Start.mac + 3.75, until: end, tracking: -1)
                words("For all your GitHub Actions jobs.", FilmType.text, at: Start.mac + 4.1, until: end)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 170)
            if t > Start.both - 0.35 {
                FilmMac(scale: 296, count: 3, height: 0.96, lifts: (0..<9).map { hop(t, wave + 0.3 + 0.06 * Double($0)) })
                    .position(x: mix(2380, 1340, pan), y: 640)
                title("Your Mac mini or Mac Studio\nruns your CI jobs.", Start.both + 0.4)
                words("Mac mini", FilmType.name, at: Start.both + 0.9).position(x: 540, y: 1000)
                words("Mac Studio", FilmType.name, at: Start.both + 1.05).position(x: 1340, y: 1000)
            }
        }
    }

    /// A job jumps once.
    private func hop(_ t: Double, _ start: Double) -> CGFloat {
        let x = part(t, start, 0.54), y = part(t, start + 0.54, 0.26)
        return 0.17 * 4 * x * (1 - x) + 0.03 * 4 * y * (1 - y)
    }
}

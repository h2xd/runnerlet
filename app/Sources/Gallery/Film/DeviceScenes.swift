import FilmStudio
import SwiftUI

extension Film {
    private func window(_ name: String, width: CGFloat) -> some View {
        let picture = parts[name]!
        return Image(nsImage: picture).resizable().frame(width: width, height: width * picture.size.height / picture.size.width)
            .clipShape(.rect(cornerRadius: width * 52 / picture.size.width, style: .continuous))
    }

    var otherMac: some View {
        let start = Start.otherMac, left = glide(part(t, start + 0.05, 1.5)), right = glide(part(t, start + 0.15, 1.5)), line = smooth(part(t, start + 1.15, 0.8))
        let screen = CGSize(width: 850, height: 850 * 0.63)
        return ZStack {
            title("See it on your other Mac.", start + 0.1)
            FilmMac(scale: 226, lifts: [0, 0, 0, nil]).position(x: 360, y: 620 + 900 * (1 - left))
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    Backdrop(isPale: true)
                    window("overview", width: 612)
                        .background {
                            RoundedRectangle(cornerRadius: 17, style: .continuous).fill(.white).shadow(color: Color(0x00226E, 0.4), radius: 20, y: 10)
                        }
                        .padding(.top, 11)
                }
                .frame(width: screen.width, height: screen.height).clipShape(.rect(cornerRadius: 16, style: .continuous))
                .padding(18)
                .background(Color(0x061A4F), in: UnevenRoundedRectangle(
                    topLeadingRadius: 34, bottomLeadingRadius: 8, bottomTrailingRadius: 8, topTrailingRadius: 34, style: .continuous))
                UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous).fill(down(.white, Color(0xB9D2FA))).frame(width: 1040, height: 30)
                    .overlay(alignment: .top) { UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(Color(0x9DBDF2)).frame(width: 170, height: 12) }
                    .shadow(color: Color(0x00226E, 0.45), radius: 34, y: 24)
            }
            .position(x: 1330, y: 590 + 900 * (1 - right))
            words("Mac mini at home", FilmType.name, at: start + 0.75).position(x: 360, y: 960)
            words("MacBook on your desk", FilmType.name, at: start + 0.9).position(x: 1330, y: 960)
            data(from: CGPoint(x: 625, y: 580), to: CGPoint(x: 862, y: 580), line, start + 1.4)
            words("Over your\nown network", FilmType.small, at: start + 1.5, .center).position(x: 743, y: 648)
        }
    }

    /// Dots that go from one Mac to the other.
    private func data(from: CGPoint, to: CGPoint, _ line: CGFloat, _ start: Double) -> some View {
        ZStack {
            Path { $0.move(to: from); $0.addLine(to: to) }.trim(from: 0, to: line).stroke(.white.opacity(0.4), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            ForEach(0..<3) { dot in
                let way = CGFloat(((t - start) * 0.55 + Double(dot) / 3).truncatingRemainder(dividingBy: 1))
                if t > start {
                    Circle().fill(.white).frame(width: 17, height: 17).position(x: mix(from.x, to.x, way), y: from.y)
                        .opacity(Double(min(way * 6, (1 - way) * 6, 1) * smooth(part(t, start, 0.5))))
                }
            }
            Image(systemName: "wifi").font(.system(size: 54, weight: .semibold)).position(x: (from.x + to.x) / 2, y: from.y - 66).opacity(Double(line))
        }
    }

    var phone: some View {
        let start = Start.phone, come = glide(part(t, start + 0.05, 1.5))
        let shape = RoundedRectangle(cornerRadius: 104, style: .continuous)
        return ZStack {
            VStack(alignment: .leading, spacing: 30) {
                words("It tells you\nwhen it\nneeds you.", FilmType.big, at: start + 0.2, tracking: -1)
                words("With messages on your iPhone.", FilmType.text, at: start + 0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 170)
            ZStack(alignment: .top) {
                shape.fill(down(Color(0x9CCBFF), Color(0x2E7BFA)))
                Capsule().fill(Color(0x061A4F)).frame(width: 176, height: 50).padding(.top, 34)
                VStack(spacing: 0) {
                    Text("Wednesday, December 23").font(.system(size: 30, weight: .semibold)).padding(.top, 112)
                    Text("9:41").font(.system(size: 140, weight: .semibold, design: .rounded)).padding(.top, -10)
                }
                .foregroundStyle(.white)
                VStack(spacing: 0) {
                    ForEach(Array(Self.messages.enumerated()), id: \.offset) { place, message in
                        let begin = place == 2 ? 0 : beat(Beat.messages[1 - place]) - 0.37, room = smooth(part(t, begin, 0.75)), show = glide(part(t, begin + 0.1, 0.9))
                        note(message.0, message.1, message.2)
                            .scaleEffect(0.9 + 0.1 * show, anchor: .top).opacity(Double(smooth(part(t, begin + 0.15, 0.5))))
                            .frame(height: (message.3 + 16) * room, alignment: .top)
                    }
                }
                .padding(.top, 350)
            }
            .frame(width: 700, height: 1300)
            .clipShape(shape)
            .overlay { shape.inset(by: -9).stroke(Color(0x061A4F), lineWidth: 18) }
            .overlay { shape.inset(by: -19).stroke(.white.opacity(0.55), lineWidth: 3) }
            .background { shape.fill(.black).shadow(color: Color(0x00226E, 0.5), radius: 50, y: 24) }
            .position(x: 1290, y: 830 + 900 * (1 - come))
        }
    }

    /// The words that the engine sends, and how high each message is.
    private static let messages: [(String, String, String, CGFloat)] = [
        ("Token expires soon", "The token “work” expires in 12 days, on January\u{a0}4.", "now", 138),
        ("A job may be frozen", "A job has used 97% of its 3 GB of RAM since 9:39 AM. It may be frozen. Look at it, and stop it when nothing moves.", "2m ago", 168),
        ("Runner image updated", "The image “node” updated itself, with runner 2.338.2.", "1h ago", 116),
    ]

    private func note(_ title: String, _ text: String, _ time: String) -> some View {
        HStack(alignment: .top, spacing: 18) {
            PhoneIconArt().scaleEffect(72 / 824).frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 17, style: .continuous)).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title).font(.system(size: 27, weight: .semibold))
                    Spacer()
                    Text(time).font(.system(size: 23)).foregroundStyle(.secondary)
                }
                Text(text).font(.system(size: 26)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 22).padding(.vertical, 20)
        .frame(width: 640)
        .background(.white.opacity(0.86), in: .rect(cornerRadius: 40, style: .continuous))
    }
}

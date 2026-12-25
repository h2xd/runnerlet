import FilmStudio
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

extension Film {
    private static let itemRight: CGFloat = 176, small: CGFloat = 1.24
    /// The part of the menu bar that is shown large. It is then as wide as the whole screen later.
    private static let end = CGSize(width: 336, height: MenuBar.height), large = FilmScreen.size.width * small / end.width

    /// Four styles of the menu bar on one picture. Then three of them leave, and
    /// the last one goes up and becomes the menu bar of a whole screen.
    var menuBar: some View {
        let start = Start.menuBar, leave = beat(Beat.leave), size = FilmScreen.size
        let first: CGFloat = 272, height = Self.end.height * Self.large, step = height + 42
        let up = smooth(part(t, leave + 0.3, 1.15)), open = smooth(part(t, leave + 0.95, 1.0)), zoom = mix(Self.large, Self.small, up)
        return ZStack {
            title("Always in your menu bar, the way you like it.", start + 0.1, until: leave + 0.15)
            title("One click opens your widgets.", leave + 1.15, until: Self.gear - 0.1)
            title("You choose what they show, and where.", Self.gear + 0.1)
            ForEach(0..<4) { place in
                let own = beat(Beat.menuBars[place]) - 0.4, come = glide(part(t, own, 1.0)), show = smooth(part(t, own, 0.45))
                let top = first + step * CGFloat(place), isLast = place == 3
                let gone = isLast ? 0 : 1050 * smooth(part(t, leave + 0.05 * Double(place), 1.05))
                display(item: place, zoom: isLast ? zoom : Self.large, height: isLast ? mix(height, size.height * Self.small, open) : height, open: isLast ? open : 0)
                    .offset(y: (isLast ? mix(top, 200, up) : top - gone) + 90 * (1 - come))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .opacity(Double(show))
            }
        }
    }

    /// The right end of the screen as far as it is open: only the menu bar, or everything.
    private func display(item: Int, zoom: CGFloat, height: CGFloat, open: CGFloat) -> some View {
        let size = FilmScreen.size, width = size.width * Self.small, corner = 30 / zoom, edge = 10 * open * Self.small / zoom
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return ZStack(alignment: .topLeading) {
            Backdrop(isPale: true)
            bar(item, menus: smooth(part(Double(open), 0.45, 0.5)))
            if open > 0 { desk }
        }
        .frame(width: size.width, height: size.height)
        .frame(width: width / zoom, height: height / zoom, alignment: .topTrailing)
        .clipShape(shape)
        .overlay { shape.inset(by: -edge / 2).stroke(Color(0x061A4F), lineWidth: edge) }
        .background { shape.fill(Color(0xDCEAFF)).shadow(color: Color(0x00226E, 0.42), radius: 37 / zoom, y: 20 / zoom) }
        .scaleEffect(zoom).frame(width: width, height: height)
    }

    private static let click = beat(Beat.panel), gear = beat(Beat.settings), press = beat(Beat.take), drop = beat(Beat.drop)

    /// What happens on the screen. A click opens the panel, the next one its
    /// settings, and there a widget is dragged to another place.
    private var desk: some View {
        let (click, gear, press, drop, size) = (Self.click, Self.gear, Self.press, Self.drop, FilmScreen.size)
        let open = glide(part(t, click + 0.05, 0.8)), page = glide(part(t, gear + 0.05, 0.9))
        let item = size.width - Self.itemRight - items[3].size.width / 2 - 10, corner = CGPoint(x: size.width - 24 - FilmScreen.panel.width, y: MenuBar.height)
        let spot = CGPoint(x: Self.settingsPlace.x + 560 * Self.settingsScale, y: Self.settingsPlace.y + 252 * Self.settingsScale), up = 126 * Self.settingsScale
        let legs = [
            Leg(click - 1.4, 1.1, CGPoint(x: item, y: 17)), Leg(gear - 1.35, 1.1, CGPoint(x: corner.x + 278, y: corner.y + 592)),
            Leg(press - 1.2, 1.0, spot), Leg(press + 0.2, drop - press - 0.2, CGPoint(x: spot.x, y: spot.y - up)),
        ]
        let drag = smooth(part(t, press + 0.2, drop - press - 0.2)), others = smooth(part(t, press + 0.5, 0.65))
        return ZStack(alignment: .topLeading) {
            if t > click {
                panel(others).scaleEffect(0.95 + 0.05 * open, anchor: .top).opacity(Double(smooth(part(t, click + 0.05, 0.4)))).offset(x: corner.x, y: corner.y)
            }
            if t > click, t < gear { labels(click + 0.45, until: gear - 0.1) }
            if t > gear {
                settings(chosen: smooth(part(t, press, 0.3)), drag: drag, others: others, lift: smooth(part(t, press, 0.25)) * (1 - smooth(part(t, drop, 0.35))))
                    .scaleEffect(Self.settingsScale * (0.93 + 0.07 * page), anchor: .topLeading)
                    .opacity(Double(smooth(part(t, gear + 0.05, 0.45))))
                    .offset(x: Self.settingsPlace.x + 26 * (1 - page), y: Self.settingsPlace.y + 26 * (1 - page))
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
            Pointer(t: t, from: CGPoint(x: 560, y: 420), legs: legs, clicks: [click, gear], hold: press...drop, zoom: Self.small)
                .opacity(Double(smooth(part(t, click - 1.9, 0.4))))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private static let settingsScale: CGFloat = 0.82, settingsPlace = CGPoint(x: 40, y: 50)

    /// A part of a picture of the app, at another place.
    private func piece(_ name: String, _ place: CGRect) -> some View {
        let picture = parts[name]!
        return Image(nsImage: picture).resizable().frame(width: picture.size.width / 2, height: picture.size.height / 2)
            .offset(x: -place.minX, y: -place.minY).frame(width: place.width, height: place.height, alignment: .topLeading).clipped()
    }

    /// A tile that is on its way from its place in one picture to that in the next.
    private func tile(_ first: String, _ from: CGRect, _ second: String, _ to: CGRect, move: CGFloat, look: CGFloat, lift: CGFloat = 0) -> some View {
        ZStack {
            piece(first, from)
            if look > 0 { piece(second, to).opacity(Double(look)) }
        }
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white)
                .shadow(color: .black.opacity(0.10 + 0.16 * Double(lift)), radius: 7 + 9 * lift, y: 3 + 7 * lift)
        }
        .scaleEffect(1 + 0.04 * lift)
        .offset(x: mix(from.minX, to.minX, move), y: mix(from.minY, to.minY, move))
    }

    /// The three tiles of a grid whose left top corner is given.
    private func grid(_ pictures: String, _ corner: CGPoint, chosen: CGFloat, drag: CGFloat, others: CGFloat, lift: CGFloat = 0) -> some View {
        func place(_ x: CGFloat, _ y: CGFloat, isWide: Bool = false) -> CGRect {
            CGRect(x: corner.x + x, y: corner.y + y, width: isWide ? 320 : 156, height: isWide ? 54 : 118)
        }
        let (first, second) = ("\(pictures)-1", "\(pictures)-2")
        return ZStack(alignment: .topLeading) {
            tile(first, place(0, 0), second, place(0, 62), move: others, look: chosen)
            tile(first, place(164, 0), second, place(164, 62), move: others, look: chosen)
            tile(first, place(0, 126, isWide: true), second, place(0, 0, isWide: true), move: drag, look: chosen, lift: lift)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func panel(_ move: CGFloat) -> some View {
        let size = FilmScreen.panel, inside = CGRect(x: 0, y: 185, width: size.width, height: 200)
        return ZStack(alignment: .topLeading) {
            piece("panel-1", CGRect(origin: .zero, size: size))
            piece("panel-empty", inside).mask { Rectangle().padding(.horizontal, 6).padding(.vertical, 9).blur(radius: 4) }.offset(y: inside.minY)
            grid("panel", CGPoint(x: 16, y: 195), chosen: move, drag: move, others: move)
        }
        .frame(width: size.width, height: size.height)
    }

    /// The page for the widgets. A click chooses a widget, and shows what can be
    /// changed about it.
    private func settings(chosen: CGFloat, drag: CGFloat, others: CGFloat, lift: CGFloat) -> some View {
        let size = FilmScreen.widgets, options: CGFloat = 340, card = CGRect(x: 262, y: 74, width: 40, height: 217)
        return ZStack(alignment: .topLeading) {
            layer("widgets-1", size)
            layer("widgets-2", size).mask(alignment: .bottom) { Rectangle().frame(height: size.height - options) }.opacity(Double(chosen))
            piece("widgets-1", card).scaleEffect(x: 10.4, anchor: .leading).offset(x: 296, y: card.minY)
            grid("widgets", CGPoint(x: 344, y: 92), chosen: chosen, drag: drag, others: others, lift: lift)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white).shadow(color: Color(0x00226E, 0.4), radius: 24, y: 13) }
    }

    /// What the panel shows, and how far down.
    private static let rows: [(String, CGFloat)] = [("CPU and RAM", 152), ("Your repositories", 309), ("The last jobs", 494)]

    private func labels(_ start: Double, until end: Double) -> some View {
        ForEach(Array(Self.rows.enumerated()), id: \.offset) { place, row in
            let show = glide(part(t, start + 0.22 * Double(place), 0.8)), hide = 1 - smooth(part(t, end - 0.4, 0.4))
            HStack(spacing: 14) {
                Text(row.0).font(Face.title(26, 650)).tracking(-0.3)
                Capsule().frame(width: 40, height: 3)
            }
            .foregroundStyle(Color.plateBottom).fixedSize().offset(x: 26 * (1 - show)).opacity(Double(min(show, hide)))
            .frame(width: 740, height: 40, alignment: .trailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.top, row.1 - 20)
        }
    }

    /// The menu bar of the screen, with one of the styles.
    private func bar(_ item: Int, menus: CGFloat) -> some View {
        let picture = items[item]
        return ZStack(alignment: .trailing) {
            HStack(spacing: 20) {
                Group {
                    Image(systemName: "apple.logo").font(.system(size: 15))
                    ForEach(["Runnerlet", "Edit", "Go", "Window", "Help"], id: \.self) { Text($0).fontWeight($0 == "Runnerlet" ? .bold : nil) }
                }
                .opacity(Double(menus))
                Spacer()
                HStack(spacing: 16) {
                    Image(systemName: "wifi")
                    Image(systemName: "switch.2")
                    Text("Wed 9:41 AM")
                }
            }
            .padding(.horizontal, 18)
            Image(nsImage: picture).resizable().frame(width: picture.size.width, height: picture.size.height)
                .frame(width: picture.size.width + 20, height: 24).background(.black.opacity(0.10), in: .capsule).padding(.trailing, Self.itemRight)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.black)
        .frame(width: FilmScreen.size.width, height: MenuBar.height)
        .background(.white.opacity(0.3))
    }
}

/// The menu bar item in four styles, drawn large.
func menuBarItems() -> [NSImage] {
    let mini = MenuBarLayout.Source(name: "Mac mini", reading: .init(busy: 2, slots: 3, cpu: Usage(mac: 0.46, jobs: 0.3), memory: Usage(mac: 0.68, jobs: 0.35)))
    let studio = MenuBarLayout.Source(name: "Studio", reading: .init(busy: 3, slots: 4, cpu: Usage(mac: 0.72, jobs: 0.6), memory: Usage(mac: 0.55, jobs: 0.4)))
    var (numbers, colored) = (MenuBarStyle(), MenuBarStyle())
    (numbers.jobs, numbers.cpu, numbers.memory) = (.number, .percent, .percent)
    colored.colored = true
    let marks: [MenuBarLayout.Mark] = [.init(name: "shop", result: .running), .init(name: "api", result: .failure), .init(name: "docs", result: .success)]
    let layouts = [
        (MenuBarLayout([mini], style: MenuBarStyle()), false), (MenuBarLayout([mini], style: numbers), false), (MenuBarLayout([mini, studio], style: colored), true),
        (MenuBarLayout([mini], marks: marks, style: colored), true),
    ]
    return layouts.map { layout, isColored in
        let image = MenuBarImage(layout: layout, inks: isColored ? Paint.shared.inks : nil).image, scale: CGFloat = 8
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(ceil(image.size.width * scale)), pixelsHigh: Int(image.size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale))
        }
        NSGraphicsContext.restoreGraphicsState()
        return NSImage(cgImage: bitmap.cgImage!, size: image.size)
    }
}

@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

// Pictures of the README that are drawn and not taken from the app.

/// The top of the screen, with the menu bar item in use.
struct MenuBar: View {
    static let height: CGFloat = 32
    /// How far the middle of the item is from the right edge.
    nonisolated static let itemFromRight: CGFloat = 196
    var layout: MenuBarLayout
    /// The titles of the menus. The first one is the name of the app.
    var menus: [String]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 20) {
                Image(systemName: "apple.logo").font(.system(size: 15))
                ForEach(menus, id: \.self) { Text($0).fontWeight($0 == menus.first ? .bold : nil) }
                Spacer()
                HStack(spacing: 16) {
                    Image(systemName: "wifi")
                    Image(systemName: "switch.2")
                    Text("Tue 9:41 AM")
                }
            }
            .padding(.horizontal, 18)
            Image(nsImage: MenuBarImage(layout: layout, inks: Paint.shared.inks).image)
                .padding(.horizontal, 10).frame(height: 24)
                .background(.primary.opacity(0.14), in: .capsule)
                .alignmentGuide(.trailing) { $0.width / 2 + Self.itemFromRight }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(height: Self.height)
        .background(scheme == .dark ? .black.opacity(0.22) : .white.opacity(0.3))
    }
}

private extension View {
    func at(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> some View {
        frame(width: width, height: height).position(x: x + width / 2, y: y + height / 2)
    }
}

/// From a push to a result, with the steps that the README explains.
struct HowItWorks: View {
    static let size = CGSize(width: 940, height: 390)
    private static let step: CGFloat = 176
    private static let scale: CGFloat = 54

    var body: some View {
        ZStack {
            VStack(spacing: 22) {
                HStack(spacing: 0) {
                    step(1, "Job waits", "on GitHub", badge: "clock.fill", at: CGSize(width: 40, height: -40)) { cloud }
                    step(2, "Engine asks", "every 15 seconds", badge: "arrow.clockwise") { mac(jobs: []) }
                    step(3, "VM starts", "from your image", badge: nil) { mac(jobs: [.left], arriving: 0.42) }
                    step(4, "Job runs", "apart from your files", badge: "play.fill") { mac(jobs: [.left, .right]) }
                    step(5, "VM is gone", "macOS has its RAM back", badge: "checkmark") { mac(jobs: [.left], gone: [.right]) }
                }
                HStack(spacing: 0) {
                    part("gearshape.fill", "Engine", "works without the app too")
                    Divider().frame(height: 34)
                    part("menubar.rectangle", "App", "shows it and has the settings")
                    Divider().frame(height: 34)
                    part("laptopcomputer", "Your other Mac", "watches over SSH")
                }
                .frame(width: 5 * Self.step, height: 76)
                .card(22)
            }
            ForEach(1..<5) { place in
                Image(systemName: "chevron.compact.right").font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    .position(x: 30 + CGFloat(place) * Self.step, y: 128)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var cloud: some View {
        ZStack {
            Image(systemName: "cloud.fill").font(.system(size: 100)).foregroundStyle(down(.white, Color(0xD3E5FF)))
                .shadow(color: .shade, radius: 8, y: 7)
            JobAlone(scale: Self.scale).offset(y: 34)
        }
    }

    private func mac(jobs: [Spot], arriving: CGFloat? = nil, gone: [Spot] = []) -> some View {
        MacWithJobs(scale: Self.scale, jobs: jobs, arriving: arriving, gone: gone)
    }

    private func step(_ number: Int, _ title: String, _ note: String, badge: String?, at place: CGSize = CGSize(width: 54, height: -54), @ViewBuilder art: () -> some View) -> some View {
        VStack(spacing: 0) {
            art().frame(width: Self.step, height: 164)
                .overlay {
                    if let badge {
                        Image(systemName: badge).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.plateBottom)
                            .frame(width: 32, height: 32).background(.white, in: .circle).shadow(color: .shade, radius: 6, y: 4)
                            .offset(place)
                    }
                }
            HStack(spacing: 6) {
                Text("\(number)").font(Face.text(12.5, 700)).foregroundStyle(Color.plateBottom)
                    .frame(width: 20, height: 20).background(.white, in: .circle)
                Text(title).font(Face.title(14, 600))
            }
            Text(note).font(Face.text(13.5, 500)).opacity(0.9).padding(.top, 6)
        }
        .foregroundStyle(.white)
        .frame(width: Self.step)
    }

    private func part(_ symbol: String, _ title: String, _ note: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(down(.plateTop, .plateBottom), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Face.title(12.5, 600))
                Text(note).font(Face.text(13, 450)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A line that bends once in each direction, with a dot at each end.
private struct Link: View {
    var from: CGPoint
    var to: CGPoint

    var body: some View {
        ZStack {
            Path { path in
                let middle = (from.x + to.x) / 2
                path.move(to: from)
                path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y))
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            ForEach([from, to], id: \.debugDescription) { Circle().fill(.white).frame(width: 9, height: 9).position($0) }
        }
        .shadow(color: .shade, radius: 5, y: 3)
    }
}

/// How the label in a workflow picks the image.
struct PickImage: View {
    static let size = CGSize(width: 940, height: 360)

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                Label("ci.yml in storefront", systemImage: "doc.text").font(Face.text(14, 650)).frame(height: 32)
                Group {
                    line(0, "jobs:")
                    line(1, "web:")
                    HStack(spacing: 0) { line(2, "runs-on: "); label("mac-mini") }.frame(height: 30)
                    line(3, "")
                    line(1, "scripts:")
                    HStack(spacing: 0) { line(2, "runs-on: "); label("mac-mini-python") }.frame(height: 30)
                }
                .font(.system(size: 16, weight: .medium, design: .monospaced))
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .card(26)
            .at(36, 48, 420, 264)
            Link(from: CGPoint(x: 456, y: 180), to: CGPoint(x: 588, y: 76))
            Link(from: CGPoint(x: 456, y: 270), to: CGPoint(x: 588, y: 180))

            image("node", "node:24-bookworm", "The image of the repository").at(596, 26, 314, 100)
            image("python", "python:3.14-bookworm", "Named in the label").at(596, 130, 314, 100)
            image("ubuntu", "ubuntu:24.04", "For other repositories").opacity(0.55).at(596, 234, 314, 100)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func line(_ depth: Int, _ words: String) -> some View {
        Text(String(repeating: "  ", count: depth) + words).frame(height: 30)
    }

    private func label(_ words: String) -> some View {
        Text(words).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 2).background(Color.plateBottom, in: .rect(cornerRadius: 8, style: .continuous))
    }

    private func image(_ name: String, _ base: String, _ note: String) -> some View {
        HStack(spacing: 12) {
            JobAlone(scale: 84).offset(y: 20).frame(width: 96, height: 100)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(Face.title(18, 600)).tracking(-0.4)
                Text(note).font(Face.text(14, 500)).opacity(0.9)
                Text(base).font(.system(size: 12, design: .monospaced)).opacity(0.7)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }
}

/// Three messages with the words that the engine sends.
struct PushMessages: View {
    static let size = CGSize(width: 940, height: 212)

    var body: some View {
        HStack(spacing: 14) {
            message("Token expires soon", "The token “work” expires in 12 days, on January 4.", "now")
            message("A job may be frozen", "A job has used 97% of its 3 GB of RAM since 9:39 AM. It may be frozen. Look at it, and stop it when nothing moves.", "2 min ago")
            message("Runner image updated", "The image “node” updated itself, with runner 2.338.2.", "1 h ago")
        }
        .padding(.horizontal, 32)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func message(_ title: String, _ words: String, _ time: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                AppIconArt(isSmall: true).scaleEffect(20 / 824).frame(width: 20, height: 20)
                Text("Runnerlet")
                Spacer()
                Text(time)
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(words).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: 148, alignment: .topLeading)
        .card(22)
    }
}

/// The same two weeks in every color mode.
struct ColorModes: View {
    static let size = CGSize(width: 940, height: 256)
    private static let days: [(passed: CGFloat, failed: CGFloat)] = [
        (24, 0), (38, 0), (20, 12), (46, 0), (34, 0), (50, 0), (28, 18), (42, 0), (30, 0), (52, 0),
    ]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(ColorMode.allCases, id: \.self) { mode in
                let inks = Inks(mode)
                VStack(alignment: .leading, spacing: 0) {
                    Text(mode.title).font(Face.text(17, 650))
                    Text(note(mode)).font(Face.text(12.5, 480)).opacity(0.7).lineLimit(1).fixedSize().padding(.top, 3)
                    Spacer(minLength: 12)
                    strip(mode, inks)
                    HStack(spacing: 12) {
                        sign(.success, "Passed", inks.passed)
                        sign(.failure, "Failed", inks.failed)
                    }
                    .padding(.top, 16)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: 192, alignment: .leading)
                .card(22)
            }
        }
        .padding(.horizontal, 32)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func note(_ mode: ColorMode) -> String {
        switch mode {
        case .standard: "Green and red"
        case .redGreen: "When red looks like green"
        case .blueYellow: "When blue looks like yellow"
        case .gray: "Without any color"
        }
    }

    private func strip(_ mode: ColorMode, _ inks: Inks) -> some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Self.days.indices, id: \.self) { index in
                let day = Self.days[index]
                VStack(spacing: 1.5) {
                    if day.failed > 0 {
                        StripPart(color: Color(nsColor: inks.failed), isMarked: mode.marksFailures, stripes: Color(nsColor: inks.sign)).frame(height: day.failed)
                    }
                    StripPart(color: Color(nsColor: inks.passed)).frame(height: day.passed)
                }
            }
        }
        .frame(height: 56, alignment: .bottom)
    }

    private func sign(_ result: JobResult, _ word: String, _ ink: NSColor) -> some View {
        HStack(spacing: 5) {
            Image(systemName: result.symbol).symbolRenderingMode(.hierarchical).font(.system(size: 15)).foregroundStyle(Color(nsColor: ink))
            Text(word).font(.system(size: 13))
        }
        .fixedSize()
    }
}

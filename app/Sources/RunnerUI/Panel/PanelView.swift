import RunnerKit
import SwiftUI

/// The overview below the menu bar: glass tiles for each Mac, as in Control
/// Center.
public struct PanelView: View {
    static let width: CGFloat = 320
    /// Room around the tiles for their shadow.
    static let margin: CGFloat = 16
    static let gap: CGFloat = 8

    let model: AppModel
    @State private var opened: Set<Machine.ID>?

    public init(model: AppModel) { self.model = model }

    private var links: [MachineLink] { model.fleet.links }
    /// The first Mac is open until the user opens another one.
    private var open: Set<Machine.ID> { opened ?? Set(links.prefix(1).map(\.id)) }

    public var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: Self.gap) {
                VStack(spacing: Self.gap) {
                    if let version = model.newVersion, model.settings.value.hiddenVersion != version {
                        HintTile(title: "Runnerlet \(version) is here", detail: "It installs when you say so.", help: "Show the new version", putAway: "Hide this until the next version") {
                            model.open(Place(.about))
                        } hide: {
                            withAnimation(.smooth) { model.settings.value.hiddenVersion = version }
                        }
                        .transition(.opacity)
                    }
                    if links.isEmpty { NoMacTile(model: model) }
                    ForEach(links) { link in
                        MachineTiles(
                            link: link, model: model,
                            isOpen: open.contains(link.id),
                            toggle: links.count > 1 ? { toggle(link.id) } : nil)
                    }
                    footer
                }
                .frame(width: Self.width)
                .padding(.horizontal, Self.margin)
                .padding(.top, 6)
                .padding(.bottom, Self.margin)
            }
        }
        .buttonBorderShape(.capsule)
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func toggle(_ id: Machine.ID) {
        withAnimation(.smooth(duration: 0.3)) { opened = open.symmetricDifference([id]) }
    }

    private var footer: some View {
        HStack(spacing: Self.gap) {
            Button { model.open(Place(.overview)) } label: {
                Label("Open Runnerlet", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .contentShape(.capsule)
            }
            .keyboardShortcut("o")
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            if let link = model.myRunner {
                Menu { PauseMenu(link: link, model: model) } label: { RoundLabel(symbol: Icon.pause.symbol) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .help("Pause jobs").accessibilityLabel("Pause jobs")
            }
            RoundButton("Settings", symbol: "gearshape.fill") { model.open(Place(.general)) }.keyboardShortcut(",")
            RoundButton("Quit", symbol: "power") { model.quit() }.keyboardShortcut("q")
        }
    }
}

private struct RoundButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        (self.title, self.symbol, self.action) = (title, symbol, action)
    }

    var body: some View {
        Button(action: action) { RoundLabel(symbol: symbol) }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct RoundLabel: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 34, height: 34)
            .contentShape(.circle)
    }
}

/// One glass surface with content.
struct Tile<Content: View>: View {
    var padding: CGFloat = 12
    var tint: Color?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(tint.map { .regular.tint($0) } ?? .regular, in: .rect(cornerRadius: 20, style: .continuous))
    }
}

private struct NoMacTile: View {
    let model: AppModel

    var body: some View {
        let isHidden = model.hidesThisMac
        Tile(padding: 18) {
            VStack(spacing: 6) {
                IconTile(icon: .mac, size: 44).padding(.bottom, 4)
                Text(isHidden ? "No Mac shown" : "No runner yet").font(.headline)
                Text(isHidden ? "This Mac has a runner, but it is hidden here." : "Run jobs on this Mac, or watch a Mac that does.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button(isHidden ? "Show This Mac" : "Set Up…") { if isHidden { model.showThisMac() } else { model.open(Place(.overview)) } }
                    .buttonStyle(.borderedProminent).padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

import RunnerKit
import SwiftUI

struct MainView: View {
    private enum Part { case sidebar }

    static let size = CGSize(width: 940, height: 680)
    /// Without the toolbar, which adds 52.
    static let smallest = CGSize(width: 760, height: 468)

    let model: AppModel
    @FocusState private var focused: Part?

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model).focused($focused, equals: .sidebar).navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            PageView(model: model)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button("Back", systemImage: "chevron.left", action: model.back)
                            .disabled(!model.canGoBack).keyboardShortcut("[")
                        Button("Forward", systemImage: "chevron.right", action: model.forward)
                            .disabled(!model.canGoForward).keyboardShortcut("]")
                    }
                }
        }
        .navigationTitle(model.place.page.title)
        // Otherwise a new window puts the cursor in the first field of its page.
        .defaultFocus($focused, .sidebar)
        .buttonBorderShape(.capsule)
        .sheet(item: Bindable(model).errand) { errand in
            // Another file, another sheet.
            if case .join(let file) = errand {
                JoinSheet(model: model, file: file).id(file)
            } else if case .addPhone(let file) = errand {
                AddPhoneSheet(link: model.canChangeRunner ? model.link : nil, file: file).id(file)
            } else if let link = model.link {
                ErrandSheet(errand: errand, link: link, model: model)
            }
        }
        .task { await model.lookAgain() }
    }
}

private struct ErrandSheet: View {
    let errand: Errand
    let link: MachineLink
    let model: AppModel

    var body: some View {
        switch errand {
        case .setUp: SetupWizard(link: link, model: model)
        case .renewToken(let id): RenewTokenSheet(link: link, id: id, model: model)
        case .join, .addPhone: EmptyView()
        }
    }
}

// MARK: Sidebar

private struct Sidebar: View {
    let model: AppModel

    var body: some View {
        List(selection: Binding(get: { model.place.page }, set: { if let page = $0 { model.go(Place(page)) } })) {
            Section { rows(Page.watching) }
            if model.canChangeRunner { Section("Runner") { rows(Page.runner) } } else if model.link != nil { Section("Runner") { rows([.alerts]) } }
            Section("App") { rows(Page.app) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            MachinePicker(model: model).padding(.horizontal, 10).padding(.bottom, 6)
        }
    }

    private var toDos: Int { model.link?.toDos(model.settings.value).count ?? 0 }

    private func rows(_ pages: [Page]) -> some View {
        ForEach(pages) { page in
            Label {
                HStack {
                    Text(page.title)
                    Spacer(minLength: 4)
                    if page == .overview, toDos > 0 { CountBadge(count: toDos).accessibilityLabel("\(toDos) to do") }
                }
            } icon: {
                PageSign(page: page)
            }
            .tag(page)
        }
    }
}

/// Blue, and white on the blue of the chosen row.
private struct PageSign: View {
    let page: Page
    @Environment(\.backgroundProminence) private var background

    var body: some View {
        Image(systemName: page.icon.symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(background == .increased ? Color.white : .running)
    }
}

/// The Mac that the pages are about. A click picks another one.
private struct MachinePicker: View {
    let model: AppModel

    var body: some View {
        if model.fleet.links.count > 1 {
            Menu {
                ForEach(model.fleet.links) { link in
                    Button { model.choose(link) } label: {
                        Label(link.name, systemImage: link.id == model.link?.id ? "checkmark" : "macmini")
                    }
                }
            } label: { row }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            if let link = model.link {
                let state = MachineState(link, engine: model.engine)
                StateBadge(state: state, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(link.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(state.words).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                IconTile(icon: .mac)
                Text(model.hidesThisMac ? "No Mac shown" : "No runner yet").font(.system(size: 13, weight: .semibold))
            }
            Spacer(minLength: 0)
            if model.fleet.links.count > 1 {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(6)
        .contentShape(.rect(cornerRadius: 10))
    }
}

// MARK: Pages

private struct PageView: View {
    let model: AppModel

    var body: some View {
        switch model.place.page {
        case .general: GeneralPage(model: model)
        case .menuBar: MenuBarPage(model: model)
        case .widgets: WidgetsPage(model: model)
        case .machines: MachinesPage(model: model)
        case .about: AboutPage(model: model)
        default:
            if let link = model.link {
                page(link).id(link.id)
            } else {
                Welcome(model: model)
            }
        }
    }

    @ViewBuilder private func page(_ link: MachineLink) -> some View {
        if link.snapshot != nil {
            runnerPage(link)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let failure = link.failure { OfflineBar(link: link, failure: failure, model: model).padding(.horizontal, 20).padding(.vertical, 8) }
                }
                .animation(.smooth, value: link.failure)
        } else if let failure = link.failure {
            NotConnected(link: link, failure: failure, model: model).wholePage()
        } else {
            Waiting(words: "Connecting to \(link.name)…", wayOut: WayOut(title: "Try Again", go: link.startOver)).wholePage()
        }
    }

    @ViewBuilder private func runnerPage(_ link: MachineLink) -> some View {
        switch model.place.page {
        case .overview: OverviewPage(link: link, model: model)
        case .jobs:
            JobsPlace(link: link, model: model)
        case .activity: ActivityPage(link: link)
        case .repos: ReposPage(link: link, model: model)
        case .images: ImagesPage(link: link)
        case .limits: LimitsPage(link: link)
        case .pause: PausePage(link: link, model: model)
        case .alerts: if model.canChangeRunner { AlertsPage(link: link, model: model) } else { AlertsElsewhere(name: link.name) }
        default: EmptyView()
        }
    }
}

/// Above the last known numbers of a Mac that is out of reach.
private struct OfflineBar: View {
    let link: MachineLink
    let failure: LinkFailure
    let model: AppModel

    var body: some View {
        let outage = Outage(failure, of: link, engine: model.engine)
        HStack(spacing: 12) {
            Image(systemName: outage.symbol).foregroundStyle(Color.attention).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(outage.title).fontWeight(.semibold)
                Text(outage.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) { OutageActions(failure: failure, link: link, model: model) }.buttonStyle(.bordered).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 860)
        .glassEffect(.regular, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// The whole page for a Mac that the app never reached.
private struct NotConnected: View {
    let link: MachineLink
    let failure: LinkFailure
    let model: AppModel

    var body: some View {
        let outage = Outage(failure, of: link, engine: model.engine)
        EmptyPage(title: outage.title, detail: outage.detail) {
            IconTile(icon: .mac, color: .attention, size: 56)
        } actions: {
            OutageActions(failure: failure, link: link, model: model)
        }
    }
}

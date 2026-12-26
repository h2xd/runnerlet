import AppKit
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

// The app with made-up Macs and widgets.

func model(_ machines: [Machine], engine: EngineService.State = .on, hasTool: Bool = true, tool: ToolInstaller = ToolInstaller(), updater: AppUpdater = AppUpdater(showing: nil)) -> AppModel {
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let settings = SettingsStore(defaults: defaults)
    settings.value.machines = machines
    if let colors { settings.value.colors = colors }
    let fleet = Fleet { machine in
        machine.route == .thisMac ? MachineLink(machine, enginePath: socket) : MachineLink(machine) { () throws(LinkFailure) in
            if ["lab", "ann@mac-studio.local"].contains(machine.route.host) { return try .socket(at: socket) }
            throw machine.route.host == "typo" ? .unknownHost : .loginRefused
        }
    }
    fleet.follow(machines)
    let model = AppModel(settings: settings, fleet: fleet, engine: EngineService(showing: engine), login: LoginItem(showing: .on), version: Release.newest.number, findTool: { hasTool }, tool: tool, updater: updater)
    return model
}

/// Puts widgets for the repositories of the first Mac in the settings: small
/// ones, or one of every kind.
func addWidgets(_ model: AppModel, varied: Bool) {
    guard let link = model.link, let now = link.snapshot else { return }
    var widgets: [RepoWidget] = []
    widgets.add(now.repos.map { RepoWidget.ID(machine: link.id, repo: $0.id) })
    if varied, widgets.count == 5 {
        (widgets[0].size, widgets[0].inMenuBar) = (.wide, true)
        (widgets[1].title, widgets[1].figure, widgets[1].chart, widgets[1].inMenuBar) = ("Runner", .time, .days, true)
        (widgets[2].size, widgets[2].chart) = (.wide, .days)
        (widgets[3].figure, widgets[3].chart) = (.off, .off)
        (widgets[4].size, widgets[4].figure, widgets[4].inMenuBar) = (.small, .count, true)
    }
    model.settings.value.widgets = widgets
}

/// The panel shows widgets of each size below CPU and RAM.
func withWidgets(_ model: AppModel, of repos: [Int64]) -> AppModel {
    guard let link = model.link else { return model }
    var widgets = repos.prefix(3).map { RepoWidget(.init(machine: link.id, repo: $0)) }
    widgets[0].size = .wide
    (widgets[1].figure, widgets[1].chart) = (.time, .days)
    model.settings.value.widgets = widgets
    model.settings.value.panel.rows = PanelStyle.Section.allCases.map { .init(section: $0, shown: [.usage, .repos, .recent].contains($0)) }
    return model
}

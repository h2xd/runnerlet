import Foundation
import Testing

@testable import RunnerKit

/// User defaults that keep everything in memory.
private final class MemoryDefaults: UserDefaults {
    var saved: Data?
    var writes = 0
    override func data(forKey defaultName: String) -> Data? { saved }
    override func set(_ value: Any?, forKey defaultName: String) {
        saved = value as? Data
        writes += 1
    }
}

private func settings(_ json: String) throws -> AppSettings {
    try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
}

private let mac = #"{"id":"11111111-1111-1111-1111-111111111111","route":{"ssh":{"_0":"mini"}},"nickname":"Attic","inMenuBar":false}"#

@MainActor @Suite struct SettingsTests {
    @Test func whatTheUserChoseComesBack() throws {
        let defaults = try #require(MemoryDefaults(suiteName: nil))
        let store = SettingsStore(defaults: defaults)
        #expect(store.value == AppSettings())
        store.value = AppSettings()
        #expect(defaults.writes == 0, "nothing changed")

        var chosen = AppSettings()
        chosen.machines = [Machine(route: .thisMac), Machine(route: .ssh("mini"), nickname: "Attic", inMenuBar: false)]
        chosen.menuBar.jobs = .number
        chosen.menuBar.cpu = .percent
        chosen.menuBar.memory = .off
        chosen.menuBar.scope = .mac
        chosen.menuBar.names = .never
        chosen.menuBar.colored = true
        chosen.menuBar.idle = .icon
        chosen.menuBar.marksToDos = false
        chosen.panel.rows.reverse()
        chosen.panel.rows[0].shown = false
        chosen.panel.recentCount = 7
        chosen.widgets = [RepoWidget(.init(machine: chosen.machines[1].id, repo: 4))]
        (chosen.widgets[0].title, chosen.widgets[0].size, chosen.widgets[0].figure) = ("Dice", .wide, .time)
        (chosen.widgets[0].chart, chosen.widgets[0].inMenuBar) = (.days, true)
        chosen.oldTokens = URL(filePath: "/old/data", directoryHint: .isDirectory)
        chosen.hiddenHint = "memory 4096 less"
        (chosen.looksForUpdates, chosen.newestVersion, chosen.hiddenVersion) = (false, "0.3.0", "0.2.0")
        chosen.colors = .blueYellow
        store.value = chosen
        #expect(SettingsStore(defaults: defaults).value == chosen)
    }

    @Test func aMissingKeyAndAnUnknownWordKeepTheRest() throws {
        let value = try settings(#"{"colors":"infrared","machines":[\#(mac)],"menuBar":{"jobs":"hexagons","cpu":"percent","colored":true}}"#)
        #expect(value.machines.map(\.nickname) == ["Attic"])
        #expect(value.machines[0].route == .ssh("mini") && !value.machines[0].inMenuBar)
        #expect(value.menuBar.jobs == .slots && value.menuBar.cpu == .percent && value.menuBar.colored)
        #expect(value.menuBar.memory == .bar && value.menuBar.marksToDos && value.oldTokens == nil)
        #expect(value.panel == PanelStyle() && value.colors == .standard)
    }

    @Test func aMissingSectionIsAddedAtTheEnd() throws {
        let value = try settings(#"{"panel":{"rows":[{"section":"history","shown":false},{"section":"usage","shown":true}]}}"#)
        #expect(value.panel.rows.map(\.section) == [.history, .usage, .running, .repos, .recent])
        #expect(value.panel.rows.map(\.shown) == [false, true, true, true, true])
        #expect(value.panel.recentCount == 3)
    }

    @Test
    func anUnknownSectionKeepsTheOtherRows() throws {
        let value = try settings(#"{"panel":{"rows":[{"section":"history","shown":false},{"section":"trends","shown":true}]}}"#)
        #expect(value.panel.rows.first == PanelStyle.Row(section: .history, shown: false))
        #expect(value.panel.rows.count == 5)
    }

    @Test func aWidgetOfAnotherVersionKeepsWhatIsKnown() throws {
        let id = #"{"machine":"11111111-1111-1111-1111-111111111111","repo":3}"#
        let value = try settings(#"{"widgets":[{"id":\#(id),"size":"wide","chart":"clock"},{"size":"wide"}]}"#)
        var known = RepoWidget(.init(machine: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, repo: 3))
        known.size = .wide
        #expect(value.widgets == [known])
    }

    @Test
    func oneStrangeMachineKeepsTheOthers() throws {
        let strange = #"{"id":"22222222-2222-2222-2222-222222222222","route":{"cloud":{}},"nickname":"","inMenuBar":true}"#
        let value = try settings(#"{"machines":[\#(mac),\#(strange)]}"#)
        #expect(value.machines.map(\.nickname) == ["Attic"])
    }
}

@Suite struct SSHConfigTests {
    @Test(arguments: [
        ("Host mini studio\n  HostName 10.0.0.2\n  User me\n", ["mini", "studio"]),
        ("host=mini\r\nHOST = studio\r\n\tHost\tattic", ["mini", "studio", "attic"]),
        ("Host *\nHost *.local web? !bad good\nHost good\n", ["good"]),
        ("# Host old\nMatch host mini\nHostName other\n", []),
        ("Host -oBad ok", ["ok"]),
        ("", []),
    ])
    func hostsOfTheConfig(config: String, hosts: [String]) {
        #expect(SSHConfig.hosts(config) == hosts)
    }

    /// `ssh -G` accepts this and reads one host.
    @Test
    func aCommentAfterTheHosts() {
        #expect(SSHConfig.hosts("Host mini # the one in the attic\n") == ["mini"])
    }

    @Test func noFileNoHosts() {
        #expect(SSHConfig.hosts(in: URL(filePath: "/nonexistent/ssh/config")) == [])
    }
}

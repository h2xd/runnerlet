import Foundation
import Testing

@testable import RunnerKit

private let (mini, lab) = (Machine(route: .thisMac), Machine(route: .ssh("lab")))

private func ids(_ repos: Int64..., on machine: Machine = mini) -> [RepoWidget.ID] {
    repos.map { RepoWidget.ID(machine: machine.id, repo: $0) }
}

private func widgets(_ sizes: String) -> [RepoWidget] {
    sizes.enumerated().map { place, size in
        var widget = RepoWidget(ids(Int64(place))[0])
        widget.size = size == "w" ? .wide : .small
        return widget
    }
}

@Suite struct RepoWidgetTests {
    @Test(arguments: [
        ("", []), ("s", [[0]]), ("w", [[0]]), ("ss", [[0, 1]]), ("sws", [[0, 2], [1]]), ("wss", [[0], [1, 2]]),
        ("sss", [[0, 1], [2]]), ("swwss", [[0, 3], [1], [2], [4]]),
    ] as [(String, [[Int64]])])
    func smallOnesFillTheGaps(sizes: String, rows: [[Int64]]) {
        #expect(widgets(sizes).rows.map { $0.map(\.id.repo) } == rows)
    }

    @Test(arguments: [("", 2, "ss"), ("", 3, "ssw"), ("", 1, "s"), ("s", 2, "ssw"), ("s", 1, "ss"), ("s", 3, "ssss"), ("w", 1, "ws")])
    func addingLeavesNoGap(before: String, count: Int64, after: String) {
        var all = widgets(before)
        all.add((10..<10 + count).flatMap { ids($0) })
        #expect(all.map { $0.size == .wide ? "w" : "s" }.joined() == after)
    }

    @Test func aRepositoryHasOneWidget() {
        var all = widgets("w")
        all.add(ids(0, 5))
        #expect(all.map(\.id.repo) == [0, 5] && all[0].size == .wide)
    }

    @Test func theSameNumberOnAnotherMacIsAnotherRepository() {
        var all: [RepoWidget] = []
        all.add(ids(1) + ids(1, on: lab))
        #expect(all.of(mini.id).count == 1 && all.of(lab.id).count == 1)
    }
}

@MainActor @Suite struct KnownWidgetTests {
    @Test func onlyWhatIsReallyGoneGoes() async throws {
        let engine = FakeEngine()
        defer { engine.stop() }
        let link = MachineLink(mini, enginePath: engine.path)
        defer { link.stop() }
        let offline = MachineLink(lab) { () throws(LinkFailure) in throw .unknownHost }
        var all: [RepoWidget] = []
        all.add(ids(1, 99) + ids(7, on: lab) + ids(1, on: Machine(route: .ssh("sold"))))
        #expect(all.known(to: [link, offline]).map(\.id) == ids(1, 99) + ids(7, on: lab), "not connected yet")
        link.start()
        try await until("online") { link.isOnline }
        #expect(all.known(to: [link, offline]).map(\.id) == ids(1) + ids(7, on: lab))

        for place in all.indices { all[place].inMenuBar = true }
        all[0].title = "Dice"
        #expect(MenuBarLayout.marks([link, offline], all).map(\.name) == ["Dice"])
        #expect(MenuBarLayout.marks([link, offline], all).first?.result == .running)
    }
}

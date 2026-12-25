import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

func snapshot(_ line: String = Fixture.update) throws -> Snapshot {
    guard case .update(_, let snapshot) = try JSONDecoder.engine.decode(EngineMessage<AnyAnswer>.self, from: Data(line.utf8)) else {
        throw NeverHappened()
    }
    return snapshot
}

@Suite struct SnapshotTests {
    @Test func snapshotOfABusyRunner() throws {
        let now = try snapshot()
        #expect(now.now == Date(timeIntervalSince1970: 1_797_990_745))
        #expect(now.machine == MachineInfo(name: "Studio Mac mini", cores: 10, memoryBytes: 16 << 30))
        #expect(now.slots == 3 && now.building && !now.draining && now.pause == nil && now.drainEndsAt == nil)
        #expect(now.running.map(\.jobId) == [91, 92])
        #expect(now.running.map(\.memWarning) == [true, false])
        #expect(now.mac?.pressure == .normal && now.history.count == 2 && now.days.map(\.date) == ["2026-12-22", "2026-12-23"])
        #expect(now.recent.map(\.result) == [.success, .failure, .stopped])
        #expect(now.recent.first?.id == 126 && now.recent.first?.duration == 6)
        #expect(now.stats.avgSeconds == 716 && now.stats.total == 127)
        #expect(now.problems.map(\.level) == [.error, .error, .warning, .warning])
    }

    @Test func repositoriesAndHowTheyRun() throws {
        let now = try snapshot()
        #expect(now.repos.map(\.name) == ["octo/storefront", "octo/api", "octo/playground"])
        #expect(now.repos.map(\.takesJobs) == [true, true, false])
        let (busy, quiet, new) = (now.repos[0], now.repos[1], now.repos[2])
        #expect(busy.recent.count == 2 && busy.days.count == 2 && busy.stats.total > 0)
        #expect(now.running(of: busy).map(\.jobId) == [91] && now.result(of: busy) == .running)
        #expect(now.running(of: quiet).isEmpty && now.result(of: quiet) == quiet.recent[0].result)
        #expect(now.result(of: new) == nil)
    }

    @Test func snapshotOfAnEmptyRunner() throws {
        let now = try snapshot(Fixture.updateEmpty)
        #expect(now.running.isEmpty && now.recent.isEmpty && now.history.isEmpty && now.problems.isEmpty && now.repos.isEmpty)
        #expect(now.stats.successRate == nil)
        #expect(now.cpu.jobs == 0 && now.memory.jobs == 0)
    }
}

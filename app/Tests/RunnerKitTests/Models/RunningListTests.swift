import Foundation
import RunnerWire
import Testing

@testable import RunnerKit

@Suite struct RunningListTests {
    private func jobs(_ count: Int, full: Set<Int> = []) -> [RunningJob] {
        (0..<count).map { number in
            RunningJob(
                vm: "\(number)", jobId: nil, repoId: 1, repo: ["o/web", "o/api", "o/api"][number % 3], workflow: "CI", branch: "main",
                startedAt: .now, memUsedBytes: 1, memLimitBytes: 2, cpuPercent: nil, memWarning: full.contains(number))
        }
    }

    @Test func countsOnlyWhatSavesALine() {
        #expect(RunningList(jobs(5), most: 4).shown.count == 5 && RunningList(jobs(5), most: 4).rest.isEmpty)
        #expect(RunningList(jobs(6), most: 4).shown.map(\.id) == ["0", "1", "2", "3"])
        #expect(RunningList(jobs(6), most: 4).rest.map(\.id) == ["4", "5"])
        #expect(RunningList([], most: 4).shown.isEmpty)
    }

    @Test func theFullOnesAreAlwaysThere() {
        #expect(RunningList(jobs(24, full: [9, 20]), most: 4).shown.map(\.id) == ["0", "1", "9", "20"])
    }

    @Test func theRestIsCountedByRepository() {
        #expect(RunningList(jobs(24), most: 4).restByRepo == "api 14 · web 6")
        #expect(RunningList(jobs(6), most: 4).restByRepo == "api 2")
    }
}

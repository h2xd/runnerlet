import RunnerWire
import Testing

@testable import RunnerKit

@Suite struct LimitsHintWordsTests {
    private func hint(_ memory: (Int, Int)?, _ cores: (Int, Int)?) -> LimitsHint {
        LimitsHint(
            jobs: 50, memPeakBytes: 2048 << 20, cpuPeakPercent: 202, memory: memory.map { .init(from: $0.0, to: $0.1) },
            cores: cores.map { .init(from: $0.0, to: $0.1) })
    }

    @Test func saysWhatIsBetterAndWhy() {
        #expect(hint(nil, nil).title == nil && !hint(nil, nil).isUseful)
        let less = hint((4096, 3072), nil)
        #expect(less.title == "3 GB for each job is enough" && less.detail == "The last 50 jobs used at most 2 GB.")
        let more = hint((2048, 3072), nil)
        #expect(more.title == "Jobs need more RAM" && more.detail == "Some of the last 50 jobs filled their RAM and failed.")
        #expect(hint(nil, (4, 3)).title == "3 cores for each job are enough" && hint(nil, (4, 1)).title == "1 core for each job is enough")
        #expect(hint(nil, (4, 3)).detail == "The last 50 jobs used at most 2 cores.")
        #expect(hint(nil, (2, 3)).title == "Jobs can use more cores" && hint(nil, (2, 3)).detail == "Most of the last 50 jobs used all of theirs.")
    }

    @Test func putsBothInOneLineWhenTheySayTheSame() {
        #expect(hint((4096, 3072), (4, 3)).title == "3 GB and 3 cores are enough")
        #expect(hint((2048, 3072), (2, 3)).title == "Jobs need more RAM and cores")
        #expect(hint((2048, 3072), (4, 3)).title == "Jobs need more RAM", "the more important one")
    }

    @Test func staysAwayUntilTheLimitsChange() {
        #expect(hint((4096, 3072), (4, 3)).topic == hint((4096, 2048), (4, 2)).topic)
        #expect(hint((4096, 3072), nil).topic != hint((3072, 2048), nil).topic)
        #expect(hint((4096, 3072), nil).topic != hint((4096, 6144), nil).topic)
        #expect(hint((4096, 3072), nil).topic != hint((4096, 3072), (4, 3)).topic)
    }
}

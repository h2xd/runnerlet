import Testing
@testable import RunnerKit

@Suite struct ThisMacTests {
    @Test func saysWhatAReportNeeds() {
        #expect(ThisMac.summary(chip: "Apple M4", memory: 16 << 30, system: (26, 5, 0)) == "Apple M4, 16 GB, macOS 26.5")
        #expect(ThisMac.summary(chip: nil, memory: 8 << 30, system: (26, 4, 1)) == "8 GB, macOS 26.4.1")
    }

    @Test func knowsTheChipOfThisMac() {
        #expect(ThisMac.summary.contains("Apple"))
    }
}

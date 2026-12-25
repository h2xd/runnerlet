import RunnerWire
import Testing

@testable import RunnerKit

private func settings(_ memory: String = "3g") -> RunSettings {
    RunSettings(maxVms: 2, memory: memory, cpus: 4, pollSeconds: 15)
}

@Suite struct RunSettingsTests {
    @Test(arguments: [
        ("3g", 3072), ("3G", 3072), ("16g", 16384),
        ("3584m", 3584), ("3584M", 3584),
        ("1048576k", 1024), ("1048576K", 1024),
        ("3221225472", 3072),
        ("", 0), ("g", 0), ("9000000000000000000g", 0),
    ])
    func readsTheMemoryInEveryUnit(memory: String, megabytes: Int) {
        #expect(settings(memory).memoryMB == megabytes)
    }

    @Test(arguments: [(1024, "1g"), (4096, "4g"), (3584, "3584m"), (4097, "4097m"), (512, "512m")])
    func writesWholeGigabytesShort(megabytes: Int, memory: String) {
        var run = settings()
        run.memoryMB = megabytes
        #expect(run.memory == memory && run.memoryMB == megabytes)
    }
}

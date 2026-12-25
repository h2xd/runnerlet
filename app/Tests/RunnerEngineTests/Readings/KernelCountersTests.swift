import Foundation
import RunnerWire
import Synchronization
import Testing

@testable import RunnerEngine

private func counters(_ readings: [KernelCounters.RawTicks]) -> KernelCounters {
    let rest = Mutex(readings)
    return KernelCounters { rest.withLock { $0.removeFirst() } }
}

@Test func busyIsUserSystemAndNice() throws {
    let kernel = counters([.init(user: 100, system: 50, idle: 1000, nice: 5), .init(user: 125, system: 60, idle: 1060, nice: 10)])
    let first = try kernel.cpu()
    let second = try kernel.cpu()
    #expect(first == CPUTicks(busy: 155, idle: 1000))
    #expect(second.busyPercent(since: first) == 40)
    #expect(second.busyPercent(since: second) == nil)
}

@Test func countersThatStartOverStayRight() throws {
    let top = UInt32.max
    let kernel = counters([
        .init(user: top - 9, system: top, idle: top - 19, nice: 0),
        .init(user: 15, system: top, idle: 55, nice: 0),
        .init(user: 15, system: 24, idle: 55, nice: 0),
    ])
    let first = try kernel.cpu()
    let second = try kernel.cpu()
    #expect(second.busy - first.busy == 25)
    #expect(second.idle - first.idle == 75)
    #expect(second.busyPercent(since: first) == 25)
    #expect(try kernel.cpu().busy - second.busy == 25)
}

@Test func thePressureLevelsOfTheKernelAreNamed() throws {
    #expect(try KernelCounters.pressure(1) == .normal)
    #expect(try KernelCounters.pressure(2) == .warn)
    #expect(try KernelCounters.pressure(4) == .critical)
    #expect(throws: KernelCounters.Failure.self) { try KernelCounters.pressure(3) }
}

@Test func theRealCountersMakeSense() throws {
    let kernel = KernelCounters()
    let memory = try kernel.memory()
    #expect(memory.freePercent > 0 && memory.freePercent <= 100)
    #expect(memory.swapUsedBytes >= 0)
    let ticks = try kernel.cpu()
    #expect(ticks.busy > 0 && ticks.idle > 0)
    #expect(throws: KernelCounters.Failure.self) { try KernelCounters.sysctl("vm.swapusage", Int64(0)) }
}

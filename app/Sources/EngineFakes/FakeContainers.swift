import Foundation
import Synchronization
@testable import RunnerEngine

/// Apple's container tool in memory.
final class FakeContainers: Containers {
    enum Call: Sendable { case startService, list, run, stop, kill, usage, images, deleteImage, build, stopBuilder }

    struct State: Sendable {
        var vms: [VM] = []
        var usage: [String: VMUsage] = [:]
        var images: [BuiltImage] = []
        /// Every VM and every build that was started, the oldest first.
        var started: [VMSpec] = []
        var builds: [BuildSpec] = []
        var stopped: [String] = []
        var killed: [String] = []
        var builderStops = 0
        var serviceStarts = 0
        /// What a build writes.
        var buildOutput = "step 1/1\n"
    }

    let hooks = Hooks<Call>()
    private let state = Mutex(State())
    private let clock: any EngineClock

    init(clock: any EngineClock, images: [String] = []) {
        self.clock = clock
        state.withLock { $0.images = images.map { BuiltImage(tag: $0, digest: "digest-of-\($0)", createdAt: clock.now) } }
    }

    var now: State { state.withLock { $0 } }
    func change<T: Sendable>(_ work: (inout State) -> T) -> T { state.withLock { work(&$0) } }

    /// The program in the VM ends, and the VM with it.
    func end(_ name: String) {
        change { state in
            state.vms.removeAll { $0.name == name }
            state.usage[name] = nil
        }
    }

    func startService() async throws {
        change { $0.serviceStarts += 1 }
        try await hooks.run(.startService)
    }

    func list() async throws -> [VM] {
        try await hooks.run(.list)
        return now.vms
    }

    func run(_ spec: VMSpec) async throws {
        try await hooks.run(.run)
        let startedAt = clock.now
        change { state in
            state.started.append(spec)
            state.vms.append(VM(name: spec.name, startedAt: startedAt))
            state.usage[spec.name] = VMUsage(name: spec.name, memUsedBytes: 512 << 20, memLimitBytes: 3 << 30, cpuTime: .zero)
        }
    }

    func stop(_ name: String) async throws {
        try await hooks.run(.stop)
        change { $0.stopped.append(name) }
        try remove(name)
    }

    func kill(_ name: String) async throws {
        try await hooks.run(.kill)
        change { $0.killed.append(name) }
        try remove(name)
    }

    private func remove(_ name: String) throws {
        guard now.vms.contains(where: { $0.name == name }) else { throw ContainerError.notFound }
        end(name)
    }

    func usage() async throws -> [VMUsage] {
        try await hooks.run(.usage)
        let state = now
        return state.vms.compactMap { state.usage[$0.name] }
    }

    func images() async throws -> [BuiltImage] {
        try await hooks.run(.images)
        return now.images
    }

    func deleteImage(_ tag: String) async throws {
        try await hooks.run(.deleteImage)
        change { $0.images.removeAll { $0.tag == tag } }
    }

    func build(_ spec: BuildSpec, output: @escaping @Sendable (Data) -> Void) async throws {
        change { $0.builds.append(spec) }
        output(Data(now.buildOutput.utf8))
        try await hooks.run(.build)
        let image = BuiltImage(tag: spec.tag, digest: "digest-\(now.builds.count)", createdAt: clock.now)
        change { state in
            state.images.removeAll { $0.tag == spec.tag }
            state.images.append(image)
        }
    }

    func stopBuilder() async throws {
        change { $0.builderStops += 1 }
        try await hooks.run(.stopBuilder)
    }
}

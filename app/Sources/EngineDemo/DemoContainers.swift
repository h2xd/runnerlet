import Foundation

@testable import EngineFakes
@testable import RunnerEngine

/// VMs that are made up, and builds that take their time.
struct DemoContainers: Containers {
    let vms = FakeContainers(clock: SystemClock())
    let scene: Scene

    init(_ scene: Scene) { self.scene = scene }

    func startService() async throws {
        if scene == .down { throw ContainerError.failed("XPC connection error: Connection invalid") }
    }

    func list() async throws -> [VM] {
        if scene == .down { throw ContainerError.failed("XPC connection error: Connection invalid") }
        return try await vms.list()
    }

    func run(_ spec: VMSpec) async throws {
        if scene == .broken { throw ContainerError.failed("no space left on device") }
        try await Task.sleep(for: .seconds(1))
        try await vms.run(spec)
    }

    func stop(_ name: String) async throws { try await vms.stop(name) }

    func kill(_ name: String) async throws {
        try await Task.sleep(for: .seconds(1))
        try await vms.kill(name)
    }

    func usage() async throws -> [VMUsage] {
        try await list().map { vm in
            let (load, age) = (Load(of: vm.name, scene.limits), Date.now.timeIntervalSince(vm.startedAt))
            return VMUsage(
                name: vm.name, memUsedBytes: load.memUsedBytes(age: age), memLimitBytes: load.memLimitBytes, cpuTime: load.cpuTime(age: age))
        }
    }

    func images() async throws -> [BuiltImage] { try await vms.images() }
    func deleteImage(_ tag: String) async throws { try await vms.deleteImage(tag) }
    func stopBuilder() async throws {}

    func build(_ spec: BuildSpec, output: @escaping @Sendable (Data) -> Void) async throws {
        let steps = scene == .broken ? 6 : 60
        output(Data("#1 [1/60] FROM \(spec.baseImage)\n".utf8))
        for step in 2...steps {
            try await Task.sleep(for: .milliseconds(400))
            output(Data("#\(step) [\(step)/60] RUN apt-get install -y --no-install-recommends package-\(100 + step) ca-certificates\n".utf8))
        }
        if scene == .broken {
            output(Data("E: Unable to locate package zipp\n".utf8))
            throw ContainerError.failed("container build exited with 100")
        }
        try await vms.build(spec, output: output)
    }
}

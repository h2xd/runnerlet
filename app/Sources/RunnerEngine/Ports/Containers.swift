import Foundation

/// Apple's `container` tool, or something that acts like it.
protocol Containers: Sendable {
    /// Starts the service behind the tool. Nothing else does after a restart of
    /// the Mac.
    func startService() async throws
    /// The VMs that run.
    func list() async throws -> [VM]
    /// Starts a VM in the background. It is gone when its program ends.
    func run(_ spec: VMSpec) async throws
    func stop(_ name: String) async throws
    /// Ends a VM now, also one that is frozen. It throws when the VM is still
    /// there after it.
    func kill(_ name: String) async throws
    /// One reading of every VM that runs.
    func usage() async throws -> [VMUsage]
    /// The images on this Mac.
    func images() async throws -> [BuiltImage]
    func deleteImage(_ tag: String) async throws
    /// Builds an image and hands over what the tool writes, piece by piece.
    /// It stops the build when the task is cancelled.
    func build(_ spec: BuildSpec, output: @escaping @Sendable (Data) -> Void) async throws
    /// Ends the VM that builds, so it gives its RAM back.
    func stopBuilder() async throws
}

enum ContainerError: Error, Equatable {
    case notInstalled
    /// The tool answered in a way that this version of the engine cannot read.
    case unreadable(String)
    /// No VM or image has this name.
    case notFound
    /// The tool failed. The text is what it said, without its "Error: ".
    case failed(String)
}

struct VM: Sendable, Equatable {
    var name: String
    var startedAt: Date
}

struct VMSpec: Sendable, Equatable {
    var name: String
    var image: String
    /// Like "3g".
    var memory: String
    var cpus: Int
    /// What the runner in the VM starts with. It works once.
    var jitConfig: String
}

struct VMUsage: Sendable, Equatable {
    var name: String
    var memUsedBytes: Int64
    var memLimitBytes: Int64
    /// The CPU time since the VM started, of all its cores together.
    var cpuTime: Duration
}

struct BuiltImage: Sendable, Equatable {
    /// Like "ubuntu:24.04". Images of Docker Hub have no registry in front.
    var tag: String
    var digest: String
    var createdAt: Date
}

struct BuildSpec: Sendable, Equatable {
    /// Holds the Dockerfile.
    var folder: URL
    var tag: String
    var baseImage: String
    var runnerVersion: String
    var extraPackages: [String]
}

import Foundation
import RunnerWire

/// Apple's program that runs the VMs. `ToolInstaller` brings it to the Mac.
public enum ContainerTool {
    public static let download = URL(string: "https://github.com/apple/container/releases/tag/\(AppleTool.version)")!
    private static let places = ["/usr/local/bin/container", "/opt/homebrew/bin/container"]

    public static var isInstalled: Bool { program != nil }
    static var program: String? { places.first(where: FileManager.default.isExecutableFile(atPath:)) }

    /// Starts Apple's service. After a restart of the Mac, the engine does the same.
    public static func start() async throws { try await start(program) }

    static func start(_ program: String?, home: URL = .homeDirectory, limit: Duration = AppleTool.startLimit) async throws {
        guard let program else { throw EngineService.Problem(sentence: "Apple’s container tool is not installed.") }
        try AppleTool.turnOffRosetta(home: home)
        let answer = await Shell.run(program, AppleTool.start, limit: limit)
        try Task.checkCancellation()
        guard !answer.wasEnded else {
            throw EngineService.Problem(sentence: "Apple’s container service took too long to start. Check your internet connection, and try again.")
        }
        guard answer.status == 0 else { throw EngineService.Problem(sentence: "Apple’s container service did not start. It says: “\(answer.lastLine)”.") }
    }
}

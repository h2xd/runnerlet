// swift-tools-version: 6.2
import PackageDescription

let onMain: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Runnerlet",
    platforms: [.macOS(.v26)],
    targets: [
        // What the app and the engine say to each other.
        .target(name: "RunnerWire"),

        // The engine: polls GitHub, runs the VMs, keeps the history.
        .target(name: "RunnerEngine", dependencies: ["RunnerWire"], resources: [.embedInCode("Images/Dockerfile")]),
        .executableTarget(name: "gh-runner", dependencies: ["RunnerEngine"]),
        // GitHub and Apple's container tool in memory. Needs a debug build. Not shipped.
        .target(name: "EngineFakes", dependencies: ["RunnerEngine"]),
        // The engine with made-up jobs, for work on the app. Not shipped.
        .executableTarget(name: "EngineDemo", dependencies: ["RunnerEngine", "EngineFakes"]),

        // The app without a view: the link to an engine, the settings, the numbers.
        .target(name: "RunnerKit", dependencies: ["RunnerWire"]),
        // The menu bar item, the panel and the window.
        .target(
            name: "RunnerUI", dependencies: ["RunnerKit"], exclude: ["MenuBar/MenuBarLetters-OFL.txt"],
            resources: [.embedInCode("MenuBar/MenuBarLetters.ttf")], swiftSettings: onMain),
        .executableTarget(name: "Runnerlet", dependencies: ["RunnerUI"], swiftSettings: onMain),
        // Writes pictures of every view, for looking at the design, and draws the film. Not shipped.
        .executableTarget(name: "Gallery", dependencies: ["RunnerUI", "FilmStudio"], swiftSettings: onMain),
        // The timing, the sound and the files of the film. Always optimized, it calculates every sound. Not shipped.
        .target(name: "FilmStudio", swiftSettings: [.unsafeFlags(["-O"])]),

        .testTarget(name: "RunnerKitTests", dependencies: ["RunnerKit"]),
        .testTarget(name: "RunnerUITests", dependencies: ["RunnerUI"]),
        .testTarget(name: "FilmStudioTests", dependencies: ["FilmStudio"]),
        .testTarget(name: "RunnerEngineTests", dependencies: ["RunnerEngine", "EngineFakes", "RunnerKit"], resources: [.copy("Containers/Answers")]),
    ]
)

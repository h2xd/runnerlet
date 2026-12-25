import Foundation
import Testing

@testable import RunnerKit

/// One of the two processes of the app, as far as the user defaults can tell.
private final class CountingDefaults: UserDefaults {
    var writes = 0
    override func set(_ value: Any?, forKey defaultName: String) {
        writes += 1
        super.set(value, forKey: defaultName)
    }
}

/// User defaults on disk that only one test uses. They have a path as their
/// name, because macOS leaves an empty file behind for every other name.
@MainActor private struct SharedDefaults {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "gh-runner-test-\(UUID().uuidString)")
    private var name: String { folder.appending(path: "defaults").path }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    func open() throws -> CountingDefaults { try #require(CountingDefaults(suiteName: name)) }

    /// Changes the settings from a real other process.
    func write(_ arguments: String...) async {
        #expect(await Shell.run("/usr/bin/defaults", ["write", name, "settings"] + arguments).status == 0)
    }

    func remove() {
        UserDefaults.standard.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: folder)
    }
}

private func hex(_ settings: AppSettings) throws -> String {
    try JSONEncoder().encode(settings).map { String(format: "%02x", $0) }.joined()
}

/// Long enough for a change to come back, if anything sends it back.
private func quiet() async throws { try await Task.sleep(for: .milliseconds(200)) }

@MainActor @Suite struct SettingsStoreTests {
    @Test func twoStoresSeeTheChangesOfEachOther() async throws {
        let shared = try SharedDefaults()
        defer { shared.remove() }
        let (menuBar, window) = (SettingsStore(defaults: try shared.open()), SettingsStore(defaults: try shared.open()))
        window.value.menuBar.jobs = .number
        try await until("the menu bar follows") { menuBar.value.menuBar.jobs == .number }
        menuBar.value.panel.recentCount = 7
        try await until("the window follows") { window.value.panel.recentCount == 7 }
        #expect(window.value == menuBar.value && window.value.menuBar.jobs == .number)
    }

    @Test func aChangeIsSavedOnceAndNotSentBack() async throws {
        let shared = try SharedDefaults()
        defer { shared.remove() }
        let (here, there) = (try shared.open(), try shared.open())
        let (window, menuBar) = (SettingsStore(defaults: here), SettingsStore(defaults: there))
        for count in 4...13 { window.value.panel.recentCount = count }
        try await until("the last change arrives") { menuBar.value.panel.recentCount == 13 }
        try await quiet()
        #expect(window.value.panel.recentCount == 13 && menuBar.value.panel.recentCount == 13)
        #expect(here.writes == 10 && there.writes == 0)
    }

    @Test(arguments: [["-data", "7b226d61"], ["-data", ""], ["-string", "hello"]])
    func brokenDataFromOutsideKeepsTheSettings(broken: [String]) async throws {
        let shared = try SharedDefaults()
        defer { shared.remove() }
        let defaults = try shared.open()
        let store = SettingsStore(defaults: defaults)
        store.value.panel.recentCount = 7
        let chosen = store.value
        let saved = defaults.data(forKey: "settings")

        await shared.write(broken[0], broken[1])
        try await until("the broken data arrives") { defaults.data(forKey: "settings") != saved }
        try await quiet()
        #expect(store.value == chosen && defaults.writes == 1)

        var next = chosen
        next.menuBar.colored = true
        await shared.write("-data", try hex(next))
        try await until("a good change still arrives") { store.value == next }
        #expect(defaults.writes == 1)
    }
}

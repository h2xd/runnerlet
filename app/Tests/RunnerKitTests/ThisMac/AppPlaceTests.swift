import Foundation
@testable import RunnerKit
import Testing

struct AppPlaceTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "place-\(UUID())", directoryHint: .isDirectory)

    private func app(_ name: String, saying text: String) throws -> URL {
        let app = folder.appending(path: "\(name)/Runnerlet.app", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: app.appending(path: "it"))
        return app
    }

    private func text(_ app: URL) throws -> String { try String(contentsOf: app.appending(path: "it"), encoding: .utf8) }

    @Test func onlyAPlaceThatIsReadOnlyDoesNotStay() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!AppPlace.isPassing(try app("here", saying: "")))
        #expect(AppPlace.isPassing(URL(filePath: "/System/Library/CoreServices/Finder.app")))
        #expect(!AppPlace.isPassing(URL(filePath: "/not/there.app")))
    }

    @Test func copiesTheAppWithoutTheMarkOfADownload() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let new = try app("disk", saying: "new")
        #expect(setxattr(new.path, "com.apple.quarantine", "0081;0;x;", 9, 0, 0) == 0)
        let place = try await AppPlace.copy(new, to: folder.appending(path: "Applications"))
        #expect(try text(place) == "new" && place.lastPathComponent == "Runnerlet.app")
        #expect(getxattr(place.path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
    }

    @Test func takesTheMarkFromTheEngine() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = try app("here", saying: "").appending(path: "it")
        #expect(setxattr(engine.path, "com.apple.quarantine", "0081;0;x;", 9, 0, 0) == 0 && AppPlace.hasMark(engine))
        AppPlace.clearMark(of: engine)
        #expect(!AppPlace.hasMark(engine))
    }

    @Test func throwsTheOldOneAwayOnlyWhenTheNewOneIsThere() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let (old, new) = (try app("Applications", saying: "old"), try app("disk", saying: "new"))
        var thrown: [String] = []
        _ = try? await AppPlace.copy(folder.appending(path: "gone/Runnerlet.app"), to: folder.appending(path: "Applications")) { thrown.append($0.path) }
        #expect(thrown.isEmpty)
        #expect(try text(old) == "old")
        _ = try await AppPlace.copy(new, to: folder.appending(path: "Applications")) {
            thrown.append(try text($0))
            try FileManager.default.removeItem(at: $0)
        }
        #expect(thrown == ["old"])
        #expect(try text(old) == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Applications").path) == ["Runnerlet.app"])
    }
}

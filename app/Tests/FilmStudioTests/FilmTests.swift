@testable import FilmStudio
import Testing

struct FilmTests {
    @Test func aSuddenChangeIsAJumpAndAMoveIsNot() {
        #expect(Movie.jumps([0, 0.1, 9, 0.1, 0], above: 1.2) == [2])
        #expect(Movie.jumps([0, 2, 4, 6, 4, 2, 0], above: 1.2).isEmpty)
        #expect(Movie.jumps([0, 0.1, 1.5, 0.1, 0], above: 3).isEmpty)
    }

    @Test func everythingHappensInOrderInsideItsScene() {
        typealias Beat = FilmPlan.Beat
        typealias Scene = FilmPlan.Scene
        let scenes: [(beats: [Double], from: Double, to: Double)] = [
            (Beat.landings, Scene.mac, Scene.both),
            ([Beat.moreJobs, Beat.advanced, Beat.field] + Beat.digits + [Beat.enter, Beat.hint] + Beat.better, Scene.limits, Scene.images),
            (Beat.images, Scene.images, Scene.menuBar),
            (Beat.menuBars + [Beat.leave, Beat.panel, Beat.settings, Beat.take, Beat.drop], Scene.menuBar, Scene.otherMac),
            (Beat.messages, Scene.phone, Scene.points),
            (Beat.ending, Scene.end, FilmPlan.seconds),
        ]
        for scene in scenes {
            let times = [scene.from] + scene.beats.map(FilmPlan.beat) + [scene.to]
            #expect(zip(times, times.dropFirst()).allSatisfy(<))
        }
    }
}
